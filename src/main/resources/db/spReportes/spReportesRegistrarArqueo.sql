-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     REGISTRA ARQUEO DE CAJA POR TURNO DE CAJERO (OPCION B CONSOLIDADA +
--                  SELLADO DE MOVIMIENTOS DEL TURNO + CIERRE ATOMICO DE SESION)
-- ============================================================================================
DROP PROCEDURE IF EXISTS sp_reportes_registrar_arqueo(INT, INT, INT, DECIMAL, JSONB, JSONB, JSONB, VARCHAR, INT);
DROP PROCEDURE IF EXISTS sp_reportes_registrar_arqueo(INT, INT, INT, NUMERIC, JSONB, JSONB, JSONB, VARCHAR, NUMERIC, NUMERIC, INT);

CREATE OR REPLACE PROCEDURE sp_reportes_registrar_arqueo(
    p_sesion_id INT,
    p_usuario_id INT,
    p_sucursal_id INT,
    p_monto_base NUMERIC(14,2),        -- Nullable: fondo inicial de caja
    p_datos_snapshot JSONB,            -- Indicadores congelados (esperado, declarado, diferencia, top)
    p_entradas_json JSONB,             -- Entradas automáticas de ventas del sistema
    p_salidas_json JSONB,              -- Reservado (vacío; salidas vienen de Movimientos sellados)
    p_periodo VARCHAR(20) DEFAULT 'Turno',
    p_monto_final NUMERIC(14,2) DEFAULT NULL,
    p_diferencia_arqueo NUMERIC(14,2) DEFAULT NULL,
    INOUT p_nuevo_reporte_id INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_fecha_inicio          TIMESTAMP;
    v_monto_inicial_sesion  NUMERIC(14,2);
    v_rol_usuario           INT;
    v_monto_base_final      NUMERIC(14,2);
    v_fecha_fin             TIMESTAMP := CURRENT_TIMESTAMP;
    v_entradas_json         JSONB := COALESCE(p_entradas_json, '[]'::JSONB);
    v_salidas_json          JSONB := COALESCE(p_salidas_json,  '[]'::JSONB);
    v_item                  JSONB;

    v_total_entradas        NUMERIC(14,2) := 0;
    v_total_salidas         NUMERIC(14,2) := 0;
    v_mov_entradas          NUMERIC(14,2) := 0;
    v_mov_salidas           NUMERIC(14,2) := 0;
    v_mov                   RECORD;
    v_duracion_sesion       INT;
BEGIN
    -- 1. Validar que la sesión pertenezca al usuario y siga abierta
    SELECT s.hora_sesion_abierta, s.monto_inicial, u.rol_id
    INTO v_fecha_inicio, v_monto_inicial_sesion, v_rol_usuario
    FROM Sesiones s
    INNER JOIN Usuarios u ON s.usuario_id = u.usuario_id
    WHERE s.sesion_id = p_sesion_id
      AND s.usuario_id = p_usuario_id
      AND s.hora_sesion_cerrada IS NULL
      AND s.marca_baja = false
    FOR UPDATE OF s;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe una sesión abierta válida (ID: %) para el usuario %.', p_sesion_id, p_usuario_id;
    END IF;

    IF v_rol_usuario = 1 AND v_monto_inicial_sesion IS NULL THEN
        RAISE EXCEPTION 'No es posible registrar el arqueo porque la caja aún no tiene monto inicial asignado por un supervisor.';
    END IF;

    IF v_rol_usuario = 1 AND (p_monto_final IS NULL OR p_monto_final < 0) THEN
        RAISE EXCEPTION 'Debe ingresar un monto final en efectivo válido (mayor o igual a 0.00).';
    END IF;

    v_monto_base_final := COALESCE(v_monto_inicial_sesion, p_monto_base, 0);

    IF jsonb_typeof(v_entradas_json) <> 'array' THEN
        RAISE EXCEPTION 'El parámetro p_entradas_json debe ser un arreglo JSON válido.';
    END IF;

    IF jsonb_typeof(v_salidas_json) <> 'array' THEN
        RAISE EXCEPTION 'El parámetro p_salidas_json debe ser un arreglo JSON válido.';
    END IF;

    -- 2. Crear cabecera del Reporte con la ventana exacta del turno
    INSERT INTO Reportes (
        sucursal_id, periodo, fecha_inicio, fecha_fin,
        monto_base, monto_final, diferencia_arqueo, monto_entradas, monto_salidas, utilidad,
        datos_snapshot, marca_baja, fecha_creacion, usuario_creacion
    )
    VALUES (
        p_sucursal_id, p_periodo, v_fecha_inicio, v_fecha_fin,
        v_monto_base_final::NUMERIC(14,2),
        CASE WHEN p_monto_final IS NOT NULL THEN p_monto_final::NUMERIC(14,2) ELSE NULL END,
        CASE WHEN p_diferencia_arqueo IS NOT NULL THEN p_diferencia_arqueo::NUMERIC(14,2) ELSE NULL END,
        0, 0, 0,
        COALESCE(p_datos_snapshot, '{}'::JSONB), false, v_fecha_fin, p_usuario_id
    )
    RETURNING reporte_id INTO p_nuevo_reporte_id;

    -- 3. Insertar Entradas de ventas del sistema
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_entradas_json)
    LOOP
        IF (v_item->>'monto')::NUMERIC(14,2) <= 0 THEN
            RAISE EXCEPTION 'Todas las entradas deben tener un monto mayor a 0.';
        END IF;

        INSERT INTO Entradas (
            reporte_id, tipo_entrada, monto, descripcion, marca_baja
        )
        VALUES (
            p_nuevo_reporte_id,
            (v_item->>'tipo_entrada')::INT,
            (v_item->>'monto')::NUMERIC(14,2),
            LEFT(TRIM(v_item->>'descripcion'), 100),
            false
        );

        v_total_entradas := v_total_entradas + (v_item->>'monto')::NUMERIC(14,2);
    END LOOP;

    -- 4. Insertar Salidas adicionales solo si fuesen provistas por sistema
    FOR v_item IN SELECT * FROM jsonb_array_elements(v_salidas_json)
    LOOP
        IF (v_item->>'monto')::NUMERIC(14,2) <= 0 THEN
            RAISE EXCEPTION 'Todas las salidas deben tener un monto mayor a 0.';
        END IF;

        INSERT INTO Salidas (
            reporte_id, tipo_salida, monto, descripcion, marca_baja
        )
        VALUES (
            p_nuevo_reporte_id,
            (v_item->>'tipo_salida')::INT,
            (v_item->>'monto')::NUMERIC(14,2),
            LEFT(TRIM(v_item->>'descripcion'), 100),
            false
        );

        v_total_salidas := v_total_salidas + (v_item->>'monto')::NUMERIC(14,2);
    END LOOP;

    -- 5. Sellar los Movimientos de este cajero durante el turno e insertarlos individualmente
    --    con su método real y detalle en Entradas / Salidas (sin fila genérica)
    FOR v_mov IN
        SELECT
            m.movimiento_id,
            m.tipo_movimiento,
            m.metodo_movimiento,
            m.monto,
            COALESCE(NULLIF(TRIM(m.detalle), ''), 'Movimiento de caja') AS detalle
        FROM Movimientos m
        WHERE m.usuario_creacion = p_usuario_id
          AND m.reporte_id IS NULL
          AND m.marca_baja = false
          AND m.fecha_creacion BETWEEN v_fecha_inicio AND v_fecha_fin
        ORDER BY m.fecha_creacion ASC, m.movimiento_id ASC
        FOR UPDATE
    LOOP
        UPDATE Movimientos
        SET
            reporte_id           = p_nuevo_reporte_id,
            fecha_modificacion   = v_fecha_fin,
            usuario_modificacion = p_usuario_id
        WHERE movimiento_id = v_mov.movimiento_id;

        IF v_mov.tipo_movimiento = 1 THEN
            INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
            VALUES (
                p_nuevo_reporte_id,
                v_mov.metodo_movimiento,
                v_mov.monto::NUMERIC(14,2),
                LEFT('Mov. Caja: ' || v_mov.detalle, 100),
                false
            );
            v_mov_entradas := v_mov_entradas + v_mov.monto;
        ELSIF v_mov.tipo_movimiento = 2 THEN
            INSERT INTO Salidas (reporte_id, tipo_salida, monto, descripcion, marca_baja)
            VALUES (
                p_nuevo_reporte_id,
                v_mov.metodo_movimiento,
                v_mov.monto::NUMERIC(14,2),
                LEFT('Mov. Caja: ' || v_mov.detalle, 100),
                false
            );
            v_mov_salidas := v_mov_salidas + v_mov.monto;
        END IF;
    END LOOP;

    v_total_entradas := v_total_entradas + v_mov_entradas;
    v_total_salidas  := v_total_salidas + v_mov_salidas;

    -- 7. Actualizar totales en Reportes (sin doble conteo)
    UPDATE Reportes
    SET
        monto_entradas = v_total_entradas::NUMERIC(14,2),
        monto_salidas  = v_total_salidas::NUMERIC(14,2),
        utilidad       = (v_total_entradas - v_total_salidas)::NUMERIC(14,2)
    WHERE reporte_id = p_nuevo_reporte_id;

    -- 8. Cerrar sesión automáticamente en la misma transacción
    CALL sp_sesiones_cerrar(p_sesion_id, p_usuario_id, v_duracion_sesion);
END;
$$;