-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     ANULA UNA VENTA Y REVIERTE EL STOCK A LOS LOTES CORRESPONDIENTES
-- ============================================================================================
DROP PROCEDURE IF EXISTS sp_ventas_anular(INT, INT);
DROP PROCEDURE IF EXISTS sp_ventas_anular(INT, INT, VARCHAR);

CREATE OR REPLACE PROCEDURE sp_ventas_anular(
    p_venta_id INT,
    p_usuario_anulacion INT, -- ID del Supervisor/Propietario
    p_motivo_anulacion VARCHAR(255)
)
LANGUAGE plpgsql
AS $$
DECLARE
    r_detalle RECORD;
    v_sucursal_id INT;
    v_stock_anterior INT := 0;
    v_stock_resultante INT := 0;
    v_motivo_limpio VARCHAR(255);
BEGIN
    v_motivo_limpio := NULLIF(TRIM(COALESCE(p_motivo_anulacion, '')), '');
    IF v_motivo_limpio IS NULL THEN
        RAISE EXCEPTION 'Debe ingresar un motivo obligatorio para anular la venta.';
    END IF;

    -- 1. Validar que la venta exista y no esté ya anulada
    SELECT sucursal_id INTO v_sucursal_id
    FROM Ventas
    WHERE venta_id = p_venta_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La venta % no existe.', p_venta_id;
    END IF;

    IF EXISTS (SELECT 1 FROM Ventas WHERE venta_id = p_venta_id AND estado = 3) THEN
        RAISE EXCEPTION 'La venta % ya se encuentra anulada.', p_venta_id;
    END IF;

    -- 2. Cambiar el estado de la venta a 3 (Anulada) registrando motivo y responsable
    UPDATE Ventas
    SET 
        estado = 3,
        anulado_por = p_usuario_anulacion,
        motivo_anulacion = v_motivo_limpio,
        fecha_modificacion = CURRENT_TIMESTAMP,
        usuario_modificacion = p_usuario_anulacion
    WHERE venta_id = p_venta_id;

    -- 3. Iterar sobre los detalles de esa venta para devolver el stock y registrar Kardex
    FOR r_detalle IN 
        SELECT dv.inventario_id, dv.producto_id, dv.cantidad, COALESCE(i.sucursal_id, v_sucursal_id, 1) AS sucursal_item
        FROM Detalles_Ventas dv
        LEFT JOIN Inventario i ON i.inventario_id = dv.inventario_id
        WHERE dv.venta_id = p_venta_id AND dv.marca_baja = false
    LOOP
        SELECT COALESCE(SUM(stock), 0) INTO v_stock_anterior
        FROM Inventario
        WHERE producto_id = r_detalle.producto_id
          AND sucursal_id = r_detalle.sucursal_item
          AND marca_baja = false;

        UPDATE Inventario
        SET 
            stock = stock + r_detalle.cantidad::INT,
            fecha_modificacion = CURRENT_TIMESTAMP,
            usuario_modificacion = p_usuario_anulacion
        WHERE inventario_id = r_detalle.inventario_id;

        v_stock_resultante := v_stock_anterior + r_detalle.cantidad::INT;

        -- Registrar ingreso en Kardex (historial_inventario: tipo 1 = Ingreso)
        INSERT INTO historial_inventario (
            sucursal_id, producto_id, tipo_movimiento,
            stock_anterior, stock_resultante,
            descripcion, marca_baja, fecha_creacion,
            usuario_creacion, usuario_autorizacion
        ) VALUES (
            r_detalle.sucursal_item, r_detalle.producto_id, 1,
            v_stock_anterior, v_stock_resultante,
            LEFT('Anulación de Venta #' || p_venta_id || ' - ' || v_motivo_limpio, 250),
            false, CURRENT_TIMESTAMP,
            p_usuario_anulacion, p_usuario_anulacion
        );
    END LOOP;
END;
$$;