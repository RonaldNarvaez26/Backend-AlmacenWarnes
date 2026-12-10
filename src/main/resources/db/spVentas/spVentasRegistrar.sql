-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     REGISTRA LA VENTA, SUS DETALLES Y DESCUENTA EL STOCK EN UNA SOLA TRANSACCIÓN
-- ============================================================================================
DROP PROCEDURE IF EXISTS sp_ventas_registrar(INT, INT, INT, INT, DECIMAL, DECIMAL, DECIMAL, DECIMAL, DECIMAL, DECIMAL, JSON, INT);

CREATE OR REPLACE PROCEDURE sp_ventas_registrar(
    p_sucursal_id INT,
    p_usuario_id INT, -- El cajero
    p_cliente_id INT, -- Nullable
    p_metodo_venta INT, -- 1=Efectivo, 2=QR, 3=Tarjeta, 4=Mixto
    p_precio_total NUMERIC(14,2),
    p_cobro_efectivo NUMERIC(14,2),
    p_cobro_qr NUMERIC(14,2),
    p_cobro_tarjeta NUMERIC(14,2),
    p_monto_recibido NUMERIC(14,2),
    p_cambio NUMERIC(14,2),
    p_detalles_json JSON, -- Estructura: [{"inventario_id": 1, "producto_id": 2, "cantidad": 1, "precio_unitario": 10.50}]
    INOUT p_nueva_venta_id INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_detalle JSON;
    v_inventario_id INT;
    v_producto_id INT;
    v_cantidad NUMERIC(14,2);
    v_precio_unitario NUMERIC(14,2);
    v_suma_detalles NUMERIC(14,2) := 0;
    v_stock_actual INT;
    v_stock_anterior INT := 0;
    v_stock_resultante INT := 0;
    v_rol_usuario INT;
    v_monto_inicial NUMERIC(14,2);
BEGIN
    -- 0. Validar que si es Cajero (rol_id = 1) tenga caja habilitada con monto inicial
    SELECT u.rol_id INTO v_rol_usuario
    FROM Usuarios u
    WHERE u.usuario_id = p_usuario_id AND u.marca_baja = false;

    IF v_rol_usuario = 1 THEN
        SELECT s.monto_inicial INTO v_monto_inicial
        FROM Sesiones s
        WHERE s.usuario_id = p_usuario_id
          AND s.hora_sesion_cerrada IS NULL
          AND s.marca_baja = false
        ORDER BY s.hora_sesion_abierta DESC
        LIMIT 1;

        IF NOT FOUND OR v_monto_inicial IS NULL THEN
            RAISE EXCEPTION 'La caja no está habilitada. Un supervisor o propietario debe ingresar el monto inicial antes de registrar ventas.';
        END IF;
    END IF;

    -- 1. Validar montos no negativos y cuadre de pagos
    IF p_precio_total IS NULL OR p_precio_total <= 0 THEN
        RAISE EXCEPTION 'El precio total de la venta debe ser mayor a 0.';
    END IF;

    IF COALESCE(p_cobro_efectivo, 0) < 0 OR COALESCE(p_cobro_qr, 0) < 0 OR COALESCE(p_cobro_tarjeta, 0) < 0 THEN
        RAISE EXCEPTION 'Los montos cobrados en Efectivo, QR y Tarjeta deben ser mayores o iguales a 0.';
    END IF;

    IF (COALESCE(p_cobro_efectivo, 0) + COALESCE(p_cobro_qr, 0) + COALESCE(p_cobro_tarjeta, 0)) <> p_precio_total THEN
        RAISE EXCEPTION 'La suma de los métodos de pago no coincide con el precio total.';
    END IF;

    -- 2. Insertar la cabecera de la Venta (Estado 2 = Finalizada/Aprobada)
    INSERT INTO Ventas (
        sucursal_id, estado, precio_total, metodo_venta, 
        cobro_qr, cobro_efectivo, cobro_tarjeta, monto_recibido, cambio, 
        cliente_id, marca_baja, fecha_creacion, usuario_creacion
    ) VALUES (
        p_sucursal_id, 2, p_precio_total, p_metodo_venta,
        COALESCE(p_cobro_qr, 0), COALESCE(p_cobro_efectivo, 0), COALESCE(p_cobro_tarjeta, 0), p_monto_recibido, p_cambio,
        p_cliente_id, false, CURRENT_TIMESTAMP, p_usuario_id
    ) RETURNING venta_id INTO p_nueva_venta_id;

    -- 3. Iterar sobre el JSON para procesar el carrito
    FOR v_detalle IN SELECT * FROM json_array_elements(p_detalles_json)
    LOOP
        v_inventario_id := (v_detalle->>'inventario_id')::INT;
        v_producto_id := (v_detalle->>'producto_id')::INT;
        v_cantidad := (v_detalle->>'cantidad')::NUMERIC(14,2);
        v_precio_unitario := (v_detalle->>'precio_unitario')::NUMERIC(14,2);

        IF v_cantidad IS NULL OR v_cantidad <= 0 THEN
            RAISE EXCEPTION 'La cantidad de cada producto vendido debe ser mayor a 0.';
        END IF;

        IF v_precio_unitario IS NULL OR v_precio_unitario < 0 THEN
            RAISE EXCEPTION 'El precio unitario de cada producto debe ser mayor o igual a 0.';
        END IF;

        v_suma_detalles := v_suma_detalles + ROUND(v_cantidad * v_precio_unitario, 2);

        -- 3.1 Bloquear la fila del inventario para evitar concurrencia (Row-level lock)
        SELECT stock INTO v_stock_actual 
        FROM Inventario 
        WHERE inventario_id = v_inventario_id
          AND marca_baja = false
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'El lote de inventario ID % no existe o se encuentra dado de baja.', v_inventario_id;
        END IF;

        -- 3.2 Hard Stop: Verificar que alcance el stock en tiempo real
        IF v_stock_actual < v_cantidad THEN
            RAISE EXCEPTION 'Stock insuficiente para el inventario ID: %', v_inventario_id;
        END IF;

        -- 3.2b Calcular stock total previo del producto en la sucursal para el Kardex
        SELECT COALESCE(SUM(stock), 0) INTO v_stock_anterior
        FROM Inventario
        WHERE producto_id = v_producto_id
          AND sucursal_id = p_sucursal_id
          AND marca_baja = false;

        -- 3.3 Descontar el stock
        UPDATE Inventario 
        SET stock = stock - v_cantidad::INT,
            fecha_modificacion = CURRENT_TIMESTAMP,
            usuario_modificacion = p_usuario_id
        WHERE inventario_id = v_inventario_id;

        v_stock_resultante := GREATEST(0, v_stock_anterior - v_cantidad::INT);

        -- 3.4 Registrar el detalle
        INSERT INTO Detalles_Ventas (
            producto_id, venta_id, inventario_id, precio_unitario, cantidad, marca_baja
        ) VALUES (
            v_producto_id, p_nueva_venta_id, v_inventario_id, v_precio_unitario, v_cantidad, false
        );

        -- 3.5 Registrar egreso en Kardex (historial_inventario: tipo 2 = Egreso)
        INSERT INTO historial_inventario (
            sucursal_id, producto_id, tipo_movimiento,
            stock_anterior, stock_resultante,
            descripcion, marca_baja, fecha_creacion,
            usuario_creacion, usuario_autorizacion
        ) VALUES (
            p_sucursal_id, v_producto_id, 2,
            v_stock_anterior, v_stock_resultante,
            'Venta #' || p_nueva_venta_id,
            false, CURRENT_TIMESTAMP,
            p_usuario_id, NULL
        );
    END LOOP;

    IF v_suma_detalles <> p_precio_total THEN
        RAISE EXCEPTION 'El total de los productos (Bs. %) no coincide con el precio total declarado (Bs. %).', v_suma_detalles, p_precio_total;
    END IF;
END;
$$;