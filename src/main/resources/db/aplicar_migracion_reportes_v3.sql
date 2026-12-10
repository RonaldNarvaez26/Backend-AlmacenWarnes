-- SCRIPT CONSOLIDADO V3: DETALLE MOVIMIENTOS EN ENTRADAS/SALIDAS + BAJA LOGICA DE REPORTES + FILTRO ESTADO
BEGIN;

-- ============================================================================
-- ARCHIVO: spReportes\fnReportesListar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     LISTAR REPORTES DE ARQUEO / CIERRES HISTORICOS (LIBRO MAYOR)
-- ============================================================================================

DROP FUNCTION IF EXISTS fn_reportes_listar(integer, character varying, date, date, integer);
DROP FUNCTION IF EXISTS fn_reportes_listar(integer, character varying, date, date, integer, character varying);

CREATE OR REPLACE FUNCTION fn_reportes_listar(
    p_sucursal_id INT DEFAULT NULL,
    p_periodo VARCHAR DEFAULT NULL,
    p_fecha_desde DATE DEFAULT NULL,
    p_fecha_hasta DATE DEFAULT NULL,
    p_usuario_id INT DEFAULT NULL,
    p_estado VARCHAR DEFAULT 'ACTIVOS'
)
RETURNS TABLE (
    reporte_id INT,
    sucursal_id INT,
    codigo_sucursal VARCHAR,
    nombre_sucursal VARCHAR,
    periodo VARCHAR,
    fecha_inicio TIMESTAMP,
    fecha_fin TIMESTAMP,
    monto_base NUMERIC(14,2),
    monto_final NUMERIC(14,2),
    diferencia_arqueo NUMERIC(14,2),
    monto_entradas NUMERIC(14,2),
    monto_salidas NUMERIC(14,2),
    utilidad NUMERIC(14,2),
    datos_snapshot JSONB,
    usuario_creacion INT,
    nombre_usuario VARCHAR,
    fecha_creacion TIMESTAMP,
    marca_baja BOOLEAN
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_estado VARCHAR := UPPER(COALESCE(NULLIF(TRIM(p_estado), ''), 'ACTIVOS'));
BEGIN
    RETURN QUERY
    SELECT
        r.reporte_id,
        r.sucursal_id,
        s.codigo_interno::VARCHAR AS codigo_sucursal,
        s.ciudad::VARCHAR AS nombre_sucursal,
        r.periodo::VARCHAR,
        r.fecha_inicio::TIMESTAMP AS fecha_inicio,
        r.fecha_fin::TIMESTAMP AS fecha_fin,
        r.monto_base,
        r.monto_final,
        r.diferencia_arqueo,
        r.monto_entradas,
        r.monto_salidas,
        r.utilidad,
        r.datos_snapshot,
        r.usuario_creacion,
        (u.nombres || ' ' || u.apellidos)::VARCHAR AS nombre_usuario,
        r.fecha_creacion,
        r.marca_baja
    FROM Reportes r
    INNER JOIN Sucursales s ON r.sucursal_id = s.sucursal_id
    INNER JOIN Usuarios u   ON r.usuario_creacion = u.usuario_id
    WHERE (
          v_estado = 'TODOS'
          OR (v_estado IN ('INACTIVOS', 'DADOS_DE_BAJA', 'BAJA') AND r.marca_baja = true)
          OR (v_estado NOT IN ('INACTIVOS', 'DADOS_DE_BAJA', 'BAJA', 'TODOS') AND r.marca_baja = false)
      )
      AND (p_sucursal_id IS NULL OR r.sucursal_id = p_sucursal_id)
      AND (p_periodo IS NULL OR r.periodo ILIKE p_periodo)
      AND (p_fecha_desde IS NULL OR r.fecha_inicio::DATE >= p_fecha_desde)
      AND (p_fecha_hasta IS NULL OR r.fecha_fin::DATE <= p_fecha_hasta)
      AND (p_usuario_id IS NULL OR r.usuario_creacion = p_usuario_id)
    ORDER BY r.fecha_creacion DESC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spReportes\fnReportesObtenerDetalle.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     OBTIENE DETALLE AUDITADO COMPLETO DE UN REPORTE (CON PARSE JSONB DE
--                  ENTRADAS, SALIDAS Y MOVIMIENTOS ASOCIADOS)
-- ============================================================================================

DROP FUNCTION IF EXISTS fn_reportes_obtener_detalle(integer);

CREATE OR REPLACE FUNCTION fn_reportes_obtener_detalle(
    p_reporte_id INT
)
RETURNS TABLE (
    reporte_id INT,
    sucursal_id INT,
    codigo_sucursal VARCHAR,
    nombre_sucursal VARCHAR,
    periodo VARCHAR,
    fecha_inicio TIMESTAMP,
    fecha_fin TIMESTAMP,
    monto_base NUMERIC(14,2),
    monto_final NUMERIC(14,2),
    diferencia_arqueo NUMERIC(14,2),
    monto_entradas NUMERIC(14,2),
    monto_salidas NUMERIC(14,2),
    utilidad NUMERIC(14,2),
    datos_snapshot JSONB,
    usuario_creacion INT,
    nombre_usuario VARCHAR,
    fecha_creacion TIMESTAMP,
    marca_baja BOOLEAN,
    entradas JSONB,
    salidas JSONB,
    movimientos JSONB
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT
        r.reporte_id,
        r.sucursal_id,
        s.codigo_interno::VARCHAR AS codigo_sucursal,
        s.ciudad::VARCHAR AS nombre_sucursal,
        r.periodo::VARCHAR,
        r.fecha_inicio::TIMESTAMP AS fecha_inicio,
        r.fecha_fin::TIMESTAMP AS fecha_fin,
        r.monto_base,
        r.monto_final,
        r.diferencia_arqueo,
        r.monto_entradas,
        r.monto_salidas,
        r.utilidad,
        r.datos_snapshot,
        r.usuario_creacion,
        (u.nombres || ' ' || u.apellidos)::VARCHAR AS nombre_usuario,
        r.fecha_creacion,
        r.marca_baja,

        COALESCE(
            (SELECT jsonb_agg(
                jsonb_build_object(
                    'entrada_id', e.entrada_id,
                    'tipo_entrada', e.tipo_entrada,
                    'descripcion_tipo', ce.descripcion,
                    'monto', e.monto,
                    'descripcion', e.descripcion
                ) ORDER BY e.entrada_id
            )
            FROM Entradas e
            LEFT JOIN Conceptos ce
                   ON e.tipo_entrada = ce.codigo AND ce.grupo_id = 4 AND ce.marca_baja = false
            WHERE e.reporte_id = r.reporte_id AND e.marca_baja = r.marca_baja),
            '[]'::JSONB
        ) AS entradas,

        COALESCE(
            (SELECT jsonb_agg(
                jsonb_build_object(
                    'salida_id', sa.salida_id,
                    'tipo_salida', sa.tipo_salida,
                    'descripcion_tipo', cs.descripcion,
                    'monto', sa.monto,
                    'descripcion', sa.descripcion
                ) ORDER BY sa.salida_id
            )
            FROM Salidas sa
            LEFT JOIN Conceptos cs
                   ON sa.tipo_salida = cs.codigo AND cs.grupo_id = 4 AND cs.marca_baja = false
            WHERE sa.reporte_id = r.reporte_id AND sa.marca_baja = r.marca_baja),
            '[]'::JSONB
        ) AS salidas,

        COALESCE(
            (SELECT jsonb_agg(
                jsonb_build_object(
                    'movimiento_id', m.movimiento_id,
                    'tipo_movimiento', m.tipo_movimiento,
                    'descripcion_tipo', ct.descripcion,
                    'metodo_movimiento', m.metodo_movimiento,
                    'descripcion_metodo', cm.descripcion,
                    'monto', m.monto,
                    'detalle', m.detalle,
                    'fecha_creacion', m.fecha_creacion
                ) ORDER BY m.fecha_creacion
            )
            FROM Movimientos m
            LEFT JOIN Conceptos ct ON m.tipo_movimiento   = ct.codigo AND ct.grupo_id = 6 AND ct.marca_baja = false
            LEFT JOIN Conceptos cm ON m.metodo_movimiento = cm.codigo AND cm.grupo_id = 4 AND cm.marca_baja = false
            WHERE m.reporte_id = r.reporte_id AND m.marca_baja = false),
            '[]'::JSONB
        ) AS movimientos

    FROM Reportes r
    INNER JOIN Sucursales s ON r.sucursal_id = s.sucursal_id
    INNER JOIN Usuarios u   ON r.usuario_creacion = u.usuario_id
    WHERE r.reporte_id = p_reporte_id;
END;
$$;

-- ============================================================================
-- ARCHIVO: spReportes\spReportesEliminar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Kenneth Lopez / Almacén Warnes
-- DESCRIPCION:     REALIZA BAJA LÓGICA DE UN REPORTE FINANCIERO O DE ARQUEO Y SUS PARTIDAS HIJAS
--                  (ENTRADAS / SALIDAS) MANTENIENDO SU AUDITORÍA HISTÓRICA
-- ============================================================================================
DROP PROCEDURE IF EXISTS sp_reportes_eliminar(INT, INT);

CREATE OR REPLACE PROCEDURE sp_reportes_eliminar(
    p_reporte_id INT,
    p_usuario_modificacion INT
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_reporte_id IS NULL OR p_reporte_id <= 0 THEN
        RAISE EXCEPTION 'Debe especificar un ID de reporte válido.';
    END IF;

    UPDATE Reportes
    SET
        marca_baja           = true,
        fecha_modificacion   = CURRENT_TIMESTAMP,
        usuario_modificacion = p_usuario_modificacion
    WHERE reporte_id = p_reporte_id
      AND marca_baja = false;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El reporte #% no existe o ya se encuentra dado de baja.', p_reporte_id;
    END IF;

    UPDATE Entradas
    SET marca_baja = true
    WHERE reporte_id = p_reporte_id
      AND marca_baja = false;

    UPDATE Salidas
    SET marca_baja = true
    WHERE reporte_id = p_reporte_id
      AND marca_baja = false;
END;
$$;

-- ============================================================================
-- ARCHIVO: spReportes\spReportesRegistrarArqueo.sql
-- ============================================================================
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

-- ============================================================================
-- ARCHIVO: spReportes\spReportesGenerarPeriodo.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Kenneth Lopez / Senior Full-Stack Engineer
-- DESCRIPCION:     GENERA UN REPORTE FINANCIERO CONSOLIDADO DE AUDITORIA POR PERIODO
--                  (DIARIO, SEMANAL, MENSUAL, ANUAL O PERSONALIZADO) PARA UNA SUCURSAL
--                  SIN ALTERAR SESIONES NI SELLAR MOVIMIENTOS INDIVIDUALES DE TURNO
-- ============================================================================================

DROP PROCEDURE IF EXISTS sp_reportes_generar_periodo(INT, VARCHAR, TIMESTAMP, TIMESTAMP, INT, INT);
DROP PROCEDURE IF EXISTS sp_reportes_generar_periodo(INT, VARCHAR, TIMESTAMP, TIMESTAMP, INT);

CREATE OR REPLACE PROCEDURE sp_reportes_generar_periodo(
    p_sucursal_id INT,
    p_periodo VARCHAR(20),
    p_fecha_inicio TIMESTAMP,
    p_fecha_fin TIMESTAMP,
    p_usuario_id INT,
    INOUT p_nuevo_reporte_id INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_periodo_limpio        VARCHAR(20);
    v_conteo_ventas         INT := 0;
    v_tot_efectivo          NUMERIC(14,2) := 0;
    v_tot_qr                NUMERIC(14,2) := 0;
    v_tot_tarjeta           NUMERIC(14,2) := 0;
    v_tot_ventas            NUMERIC(14,2) := 0;

    v_cant_movimientos      INT := 0;
    v_mov_entradas          NUMERIC(14,2) := 0;
    v_mov_salidas           NUMERIC(14,2) := 0;

    v_cant_lotes_aprobados  INT := 0;
    v_total_compras_lotes   NUMERIC(14,2) := 0;
    v_lotes_aprobados       JSONB := '[]'::JSONB;

    v_total_entradas        NUMERIC(14,2) := 0;
    v_total_salidas         NUMERIC(14,2) := 0;
    v_utilidad              NUMERIC(14,2) := 0;

    v_top_productos         JSONB := '[]'::JSONB;
    v_snapshot              JSONB;
    v_mov                   RECORD;
BEGIN
    -- 1. Validaciones de parametros
    IF p_sucursal_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM Sucursales WHERE sucursal_id = p_sucursal_id AND marca_baja = false
    ) THEN
        RAISE EXCEPTION 'La sucursal seleccionada (ID: %) no existe o se encuentra inactiva.', p_sucursal_id;
    END IF;

    IF p_fecha_inicio IS NULL OR p_fecha_fin IS NULL THEN
        RAISE EXCEPTION 'Debe especificar fecha y hora de inicio y fin para el corte de período.';
    END IF;

    IF p_fecha_inicio > p_fecha_fin THEN
        RAISE EXCEPTION 'La fecha de inicio (%) no puede ser posterior a la fecha de fin (%).', p_fecha_inicio, p_fecha_fin;
    END IF;

    v_periodo_limpio := COALESCE(NULLIF(TRIM(p_periodo), ''), 'Personalizado');

    -- 2. Consolidar ventas aprobadas dentro del rango
    SELECT
        COUNT(*)::INT,
        COALESCE(SUM(v.cobro_efectivo), 0)::NUMERIC(14,2),
        COALESCE(SUM(v.cobro_qr), 0)::NUMERIC(14,2),
        COALESCE(SUM(v.cobro_tarjeta), 0)::NUMERIC(14,2),
        COALESCE(SUM(v.precio_total), 0)::NUMERIC(14,2)
    INTO
        v_conteo_ventas,
        v_tot_efectivo,
        v_tot_qr,
        v_tot_tarjeta,
        v_tot_ventas
    FROM Ventas v
    WHERE v.sucursal_id = p_sucursal_id
      AND v.estado = 2 -- Finalizada / Aprobada
      AND v.marca_baja = false
      AND v.fecha_creacion BETWEEN p_fecha_inicio AND p_fecha_fin;

    -- 3. Consolidar movimientos de caja activos dentro del rango (sin alterar su estado de sellado)
    SELECT
        COUNT(*)::INT,
        COALESCE(SUM(CASE WHEN m.tipo_movimiento = 1 THEN m.monto ELSE 0 END), 0)::NUMERIC(14,2),
        COALESCE(SUM(CASE WHEN m.tipo_movimiento = 2 THEN m.monto ELSE 0 END), 0)::NUMERIC(14,2)
    INTO
        v_cant_movimientos,
        v_mov_entradas,
        v_mov_salidas
    FROM Movimientos m
    WHERE m.sucursal_id = p_sucursal_id
      AND m.marca_baja = false
      AND m.fecha_creacion BETWEEN p_fecha_inicio AND p_fecha_fin;

    -- 3b. Consolidar pagos a proveedores / compras de mercadería por TODOS los lotes aprobados del período
    SELECT
        COUNT(DISTINCT l.lote_id)::INT,
        COALESCE(SUM(l.precio_lote), 0)::NUMERIC(14,2),
        COALESCE(
            jsonb_agg(
                jsonb_build_object(
                    'loteId', l.lote_id,
                    'descripcionLote', l.descripcion,
                    'producto', p.nombre_producto,
                    'codigoInterno', p.codigo_interno,
                    'proveedor', COALESCE(pr.nombre_empresa, 'Sin proveedor / Compra directa'),
                    'cantidad', l.cantidad,
                    'costoUnitario', l.costo_unitario,
                    'precioLote', l.precio_lote,
                    'fechaIngreso', l.fecha_creacion
                ) ORDER BY l.fecha_creacion ASC, l.lote_id ASC
            ),
            '[]'::JSONB
        )
    INTO
        v_cant_lotes_aprobados,
        v_total_compras_lotes,
        v_lotes_aprobados
    FROM Lotes l
    INNER JOIN Inventario i   ON i.lote_id = l.lote_id
    INNER JOIN Productos p    ON p.producto_id = i.producto_id
    LEFT  JOIN Proveedores pr ON pr.proveedor_id = l.proveedor_id
    WHERE i.sucursal_id = p_sucursal_id
      AND l.marca_baja = false
      AND l.fecha_creacion BETWEEN p_fecha_inicio AND p_fecha_fin;

    -- 4. Obtener top 5 productos mas vendidos en el rango
    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'producto', rp.producto,
                'cantidad', rp.cantidad,
                'subtotal', rp.subtotal
            )
        ),
        '[]'::JSONB
    )
    INTO v_top_productos
    FROM (
        SELECT
            p.nombre_producto AS producto,
            SUM(dv.cantidad)::INT AS cantidad,
            COALESCE(SUM(dv.cantidad * dv.precio_unitario), 0)::NUMERIC(14,2) AS subtotal
        FROM Detalles_Ventas dv
        INNER JOIN Ventas v    ON dv.venta_id = v.venta_id
        INNER JOIN Productos p ON dv.producto_id = p.producto_id
        WHERE v.sucursal_id = p_sucursal_id
          AND v.estado = 2
          AND v.marca_baja = false
          AND dv.marca_baja = false
          AND v.fecha_creacion BETWEEN p_fecha_inicio AND p_fecha_fin
        GROUP BY p.producto_id, p.nombre_producto
        ORDER BY SUM(dv.cantidad) DESC
        LIMIT 5
    ) rp;

    -- 5. Calcular totales consolidados (incluyendo egresos por lotes aprobados)
    v_total_entradas := v_tot_ventas + v_mov_entradas;
    v_total_salidas  := v_mov_salidas + v_total_compras_lotes;
    v_utilidad       := v_total_entradas - v_total_salidas;

    -- 6. Construir snapshot estructurado y compatible con el modal de auditoria
    v_snapshot := jsonb_build_object(
        'tipo', 'CortePeriodo',
        'periodo', v_periodo_limpio,
        'sucursalId', p_sucursal_id,
        'rango', jsonb_build_object(
            'fechaInicio', p_fecha_inicio,
            'fechaFin', p_fecha_fin
        ),
        'resumenVentas', jsonb_build_object(
            'conteo', v_conteo_ventas,
            'efectivo', v_tot_efectivo,
            'qr', v_tot_qr,
            'tarjeta', v_tot_tarjeta,
            'total', v_tot_ventas
        ),
        'resumenMovimientos', jsonb_build_object(
            'cantidad', v_cant_movimientos,
            'entradas', v_mov_entradas,
            'salidas', v_mov_salidas
        ),
        'resumenComprasProveedores', jsonb_build_object(
            'cantidadLotes', v_cant_lotes_aprobados,
            'totalCompras', v_total_compras_lotes
        ),
        'lotesAprobados', v_lotes_aprobados,
        'totalesArqueo', jsonb_build_object(
            'entradasDeclaradas', v_total_entradas,
            'salidasDeclaradas', v_total_salidas,
            'utilidad', v_utilidad,
            'diferencia', 0.00
        ),
        'topProductos', v_top_productos
    );

    -- 7. Insertar registro cabecera en Reportes
    INSERT INTO Reportes (
        sucursal_id, periodo, fecha_inicio, fecha_fin,
        monto_base, monto_entradas, monto_salidas, utilidad,
        datos_snapshot, marca_baja, fecha_creacion, usuario_creacion
    )
    VALUES (
        p_sucursal_id,
        v_periodo_limpio,
        p_fecha_inicio,
        p_fecha_fin,
        0.00,
        v_total_entradas::NUMERIC(14,2),
        v_total_salidas::NUMERIC(14,2),
        v_utilidad::NUMERIC(14,2),
        v_snapshot,
        false,
        CURRENT_TIMESTAMP,
        p_usuario_id
    )
    RETURNING reporte_id INTO p_nuevo_reporte_id;

    -- 8. Insertar partidas de Entradas desglosadas por canal + cada movimiento de entrada con su detalle
    IF v_tot_efectivo > 0 THEN
        INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
        VALUES (p_nuevo_reporte_id, 1, v_tot_efectivo::NUMERIC(14,2), 'Ventas en efectivo del período', false);
    END IF;

    IF v_tot_qr > 0 THEN
        INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
        VALUES (p_nuevo_reporte_id, 2, v_tot_qr::NUMERIC(14,2), 'Ventas por QR del período', false);
    END IF;

    IF v_tot_tarjeta > 0 THEN
        INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
        VALUES (p_nuevo_reporte_id, 3, v_tot_tarjeta::NUMERIC(14,2), 'Ventas con tarjeta del período', false);
    END IF;

    -- 9. Insertar cada movimiento de caja (entrada o salida) individualmente con su método y detalle real
    FOR v_mov IN
        SELECT
            m.tipo_movimiento,
            m.metodo_movimiento,
            m.monto,
            COALESCE(NULLIF(TRIM(m.detalle), ''), 'Movimiento de caja') AS detalle
        FROM Movimientos m
        WHERE m.sucursal_id = p_sucursal_id
          AND m.marca_baja = false
          AND m.fecha_creacion BETWEEN p_fecha_inicio AND p_fecha_fin
        ORDER BY m.fecha_creacion ASC, m.movimiento_id ASC
    LOOP
        IF v_mov.tipo_movimiento = 1 THEN
            INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
            VALUES (
                p_nuevo_reporte_id,
                v_mov.metodo_movimiento,
                v_mov.monto::NUMERIC(14,2),
                LEFT('Mov. Caja: ' || v_mov.detalle, 100),
                false
            );
        ELSIF v_mov.tipo_movimiento = 2 THEN
            INSERT INTO Salidas (reporte_id, tipo_salida, monto, descripcion, marca_baja)
            VALUES (
                p_nuevo_reporte_id,
                v_mov.metodo_movimiento,
                v_mov.monto::NUMERIC(14,2),
                LEFT('Mov. Caja: ' || v_mov.detalle, 100),
                false
            );
        END IF;
    END LOOP;

    -- 10. Insertar partida consolidada de Pago a Proveedores (lotes aprobados)
    IF v_total_compras_lotes > 0 THEN
        INSERT INTO Salidas (reporte_id, tipo_salida, monto, descripcion, marca_baja)
        VALUES (
            p_nuevo_reporte_id,
            5,
            v_total_compras_lotes::NUMERIC(14,2),
            LEFT('Pago a proveedores (' || v_cant_lotes_aprobados || ' lotes aprobados)', 100),
            false
        );
    END IF;

END;
$$;

COMMIT;
