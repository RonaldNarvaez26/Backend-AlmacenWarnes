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
