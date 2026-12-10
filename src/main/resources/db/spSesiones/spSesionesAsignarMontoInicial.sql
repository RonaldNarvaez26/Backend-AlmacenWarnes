-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     ASIGNA O MODIFICA EL MONTO INICIAL DE CAJA PARA UN TURNO ACTIVO DE CAJERO.
--                  SOLO PERMITE EDITAR SI EL CAJERO AUN TIENE 0 VENTAS EN EL TURNO.
-- ============================================================================================

DROP PROCEDURE IF EXISTS sp_sesiones_asignar_monto_inicial(INT, NUMERIC, INT, INT);

CREATE OR REPLACE PROCEDURE sp_sesiones_asignar_monto_inicial(
    p_sesion_id INT,
    p_monto_inicial NUMERIC(14,2),
    p_supervisor_id INT,
    INOUT p_conteo_ventas INT DEFAULT 0
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_usuario_id     INT;
    v_rol_id         INT;
    v_hora_abierta   TIMESTAMP;
    v_monto_actual   NUMERIC(14,2);
BEGIN
    IF p_monto_inicial IS NULL OR p_monto_inicial < 0 THEN
        RAISE EXCEPTION 'El monto inicial debe ser un valor mayor o igual a 0.00.';
    END IF;

    SELECT s.usuario_id, u.rol_id, s.hora_sesion_abierta, s.monto_inicial
    INTO v_usuario_id, v_rol_id, v_hora_abierta, v_monto_actual
    FROM Sesiones s
    INNER JOIN Usuarios u ON s.usuario_id = u.usuario_id
    WHERE s.sesion_id = p_sesion_id
      AND s.hora_sesion_cerrada IS NULL
      AND s.marca_baja = false
    FOR UPDATE OF s;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No existe una sesión abierta activa (ID: %) para asignar el monto inicial.', p_sesion_id;
    END IF;

    IF v_rol_id <> 1 THEN
        RAISE EXCEPTION 'Solo las sesiones de usuarios con rol Cajero requieren habilitación de monto inicial.';
    END IF;

    SELECT COUNT(*)::INT
    INTO p_conteo_ventas
    FROM Ventas v
    WHERE v.usuario_creacion = v_usuario_id
      AND v.estado = 2
      AND v.marca_baja = false
      AND v.fecha_creacion >= v_hora_abierta;

    IF v_monto_actual IS NOT NULL AND p_conteo_ventas > 0 THEN
        RAISE EXCEPTION 'No se puede modificar el monto inicial porque el cajero ya registró % venta(s) en este turno. Use Movimientos de Caja para registrar ajustes.', p_conteo_ventas;
    END IF;

    UPDATE Sesiones
    SET
        monto_inicial      = p_monto_inicial,
        habilitado_por     = p_supervisor_id,
        fecha_habilitacion = CURRENT_TIMESTAMP
    WHERE sesion_id = p_sesion_id;
END;
$$;
