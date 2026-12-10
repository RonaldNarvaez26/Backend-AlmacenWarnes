-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     OBTENER LA SESIÓN ABIERTA ACTUAL DE UN USUARIO PARA CÁLCULO DE ARQUEO
-- ============================================================================================
DROP FUNCTION IF EXISTS fn_sesiones_obtener_activa(INT);

CREATE OR REPLACE FUNCTION fn_sesiones_obtener_activa(
    p_usuario_id INT
)
RETURNS TABLE (
    sesion_id INT,
    usuario_id INT,
    hora_sesion_abierta TIMESTAMP,
    minutos_transcurridos INT,
    monto_inicial NUMERIC(14,2),
    caja_habilitada BOOLEAN,
    conteo_ventas INT
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT
        s.sesion_id,
        s.usuario_id,
        s.hora_sesion_abierta,
        GREATEST(
            0,
            ROUND(EXTRACT(EPOCH FROM (CURRENT_TIMESTAMP - s.hora_sesion_abierta)) / 60.0)::INT
        ) AS minutos_transcurridos,
        s.monto_inicial,
        (s.monto_inicial IS NOT NULL) AS caja_habilitada,
        COALESCE(vt.conteo, 0)::INT AS conteo_ventas
    FROM Sesiones s
    LEFT JOIN LATERAL (
        SELECT COUNT(*)::INT AS conteo
        FROM Ventas v
        WHERE v.usuario_creacion = s.usuario_id
          AND v.estado = 2
          AND v.marca_baja = false
          AND v.fecha_creacion >= s.hora_sesion_abierta
    ) vt ON true
    WHERE s.usuario_id = p_usuario_id
      AND s.hora_sesion_cerrada IS NULL
      AND s.marca_baja = false
    ORDER BY s.hora_sesion_abierta DESC
    LIMIT 1;
END;
$$;