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
