CREATE OR REPLACE PROCEDURE spInventarioPendientesAprobar(
    p_inventario_pendiente_id INT,
    p_usuario_revision INT,
    p_proveedor_id INT DEFAULT NULL,
    p_descripcion_lote VARCHAR(100) DEFAULT NULL,
    p_precio_lote NUMERIC(14,2) DEFAULT NULL,
    p_fecha_vencimiento DATE DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
    v_producto_id INT;
    v_categoria_id INT;
    v_nombre_producto VARCHAR(100);
    v_codigo_barras VARCHAR(100);
    v_codigo_interno VARCHAR(10);
    v_stock_ingresado INT;
    v_precio_compra NUMERIC(14,2);
    v_precio_venta NUMERIC(14,2);
    v_proveedor_id INT;
    v_descripcion_lote VARCHAR(100);
    v_precio_lote NUMERIC(14,2);
    v_fecha_vencimiento DATE;
    v_sucursal_id INT;
    v_nuevo_lote_id INT;
    v_usuario_creacion_solicitud INT;
    v_stock_anterior INT := 0;
    v_stock_resultante INT := 0;
BEGIN
    -- Seleccionar columnas físicas incluyendo lote, sucursal_id y vencimiento desde inventario_pendientes
    SELECT producto_id, sucursal_id, categoria_id, nombre_producto, codigo_barras, codigo_interno, 
           stock_ingresado, precio_compra, precio_venta, proveedor_id, descripcion_lote, fecha_vencimiento,
           usuario_creacion
    INTO v_producto_id, v_sucursal_id, v_categoria_id, v_nombre_producto, v_codigo_barras, v_codigo_interno,
         v_stock_ingresado, v_precio_compra, v_precio_venta, v_proveedor_id, v_descripcion_lote, v_fecha_vencimiento,
         v_usuario_creacion_solicitud
    FROM inventario_pendientes
    WHERE inventario_pendiente_id = p_inventario_pendiente_id
      AND marca_baja = FALSE
      AND estado IN (1, 4);

    IF v_nombre_producto IS NULL THEN
        RAISE EXCEPTION 'El registro pendiente con ID % no existe o ya fue procesado.', p_inventario_pendiente_id;
    END IF;

    -- Garantizar sucursal válida (si viniera nula, por defecto 1)
    v_sucursal_id := COALESCE(v_sucursal_id, 1);

    -- Priorizar parámetros de llamada si fueron explícitamente suministrados, de lo contrario conservar lo guardado en inventario_pendientes
    IF p_proveedor_id IS NOT NULL THEN
        v_proveedor_id := p_proveedor_id;
    END IF;
    IF p_descripcion_lote IS NOT NULL AND TRIM(p_descripcion_lote) <> '' THEN
        v_descripcion_lote := TRIM(p_descripcion_lote);
    END IF;
    IF p_fecha_vencimiento IS NOT NULL THEN
        v_fecha_vencimiento := p_fecha_vencimiento;
    END IF;

    -- Si no vino proveedor y el producto ya existia en inventario, consultar el proveedor del lote previo
    IF v_proveedor_id IS NULL AND v_producto_id IS NOT NULL THEN
        SELECT l.proveedor_id INTO v_proveedor_id
        FROM lotes l
        JOIN inventario i ON i.lote_id = l.lote_id
        WHERE i.producto_id = v_producto_id AND l.marca_baja = FALSE
        ORDER BY l.lote_id DESC
        LIMIT 1;
    END IF;

    v_descripcion_lote := COALESCE(v_descripcion_lote, 'Lote ' || v_codigo_interno);
    v_precio_lote := COALESCE(p_precio_lote, v_precio_compra * v_stock_ingresado);

    -- Validar colision de codigo de barras en otro producto activo
    IF v_codigo_barras IS NOT NULL AND TRIM(v_codigo_barras) <> '' THEN
        IF EXISTS (
            SELECT 1 FROM productos
            WHERE codigo_barras = TRIM(v_codigo_barras)
              AND marca_baja = FALSE
              AND (v_producto_id IS NULL OR producto_id <> v_producto_id)
        ) THEN
            RAISE EXCEPTION 'El codigo de barras % ya se encuentra registrado en otro producto.', v_codigo_barras;
        END IF;
    END IF;

    -- Resolver ID de producto existente o nuevo
    IF v_producto_id IS NULL AND v_codigo_barras IS NOT NULL AND TRIM(v_codigo_barras) <> '' THEN
        SELECT producto_id INTO v_producto_id
        FROM productos
        WHERE codigo_barras = TRIM(v_codigo_barras) AND marca_baja = FALSE
        LIMIT 1;
    END IF;

    IF v_producto_id IS NULL AND v_codigo_interno IS NOT NULL THEN
        SELECT producto_id INTO v_producto_id
        FROM productos
        WHERE codigo_interno = v_codigo_interno AND marca_baja = FALSE
        LIMIT 1;
    END IF;

    -- Insertar o actualizar producto maestro (garantizando NOT NULL en codigo_barras segun esquema original)
    IF v_producto_id IS NULL THEN
        INSERT INTO productos (
            categoria_id, codigo_barras, nombre_producto, codigo_interno,
            precio_compra, precio_venta, estado, marca_baja, fecha_creacion, usuario_creacion
        ) VALUES (
            v_categoria_id,
            COALESCE(NULLIF(TRIM(v_codigo_barras), ''), v_codigo_interno),
            v_nombre_producto,
            v_codigo_interno,
            v_precio_compra,
            v_precio_venta,
            1,
            FALSE,
            CURRENT_TIMESTAMP,
            p_usuario_revision
        )
        RETURNING producto_id INTO v_producto_id;
    ELSE
        UPDATE productos
        SET nombre_producto = v_nombre_producto,
            categoria_id = COALESCE(v_categoria_id, categoria_id),
            codigo_barras = COALESCE(NULLIF(TRIM(v_codigo_barras), ''), codigo_barras),
            precio_compra = v_precio_compra,
            precio_venta = v_precio_venta,
            fecha_modificacion = CURRENT_TIMESTAMP,
            usuario_modificacion = p_usuario_revision
        WHERE producto_id = v_producto_id AND marca_baja = FALSE;
    END IF;

    -- Crear registro de lote físico
    INSERT INTO lotes (
        proveedor_id, descripcion, cantidad, precio_lote, costo_unitario,
        fecha_vencimiento, marca_baja, fecha_creacion, usuario_creacion
    ) VALUES (
        v_proveedor_id,
        v_descripcion_lote,
        v_stock_ingresado,
        v_precio_lote,
        v_precio_compra,
        v_fecha_vencimiento,
        FALSE,
        CURRENT_TIMESTAMP,
        p_usuario_revision
    )
    RETURNING lote_id INTO v_nuevo_lote_id;

    -- Calcular stock previo del producto en la sucursal antes de asentar el nuevo lote
    SELECT COALESCE(SUM(stock), 0) INTO v_stock_anterior
    FROM inventario
    WHERE producto_id = v_producto_id AND sucursal_id = v_sucursal_id AND marca_baja = FALSE;

    v_stock_resultante := v_stock_anterior + v_stock_ingresado;

    -- Crear el registro en inventario físico con sucursal_id real
    INSERT INTO inventario (
        sucursal_id, lote_id, producto_id, stock, en_descuento,
        marca_baja, fecha_creacion, usuario_creacion
    ) VALUES (
        v_sucursal_id,
        v_nuevo_lote_id,
        v_producto_id,
        v_stock_ingresado,
        FALSE,
        FALSE,
        CURRENT_TIMESTAMP,
        p_usuario_revision
    );

    -- Registrar movimiento en kardex historial_inventario (Tipo 1: Ingreso)
    INSERT INTO historial_inventario (
        sucursal_id, producto_id, tipo_movimiento,
        stock_anterior, stock_resultante,
        descripcion, marca_baja, fecha_creacion,
        usuario_creacion, usuario_autorizacion
    ) VALUES (
        v_sucursal_id,
        v_producto_id,
        1, -- 1 = Ingreso
        v_stock_anterior,
        v_stock_resultante,
        COALESCE('Ingreso por aprobacion en Sala de Espera' || CASE WHEN v_descripcion_lote IS NOT NULL THEN ' - ' || v_descripcion_lote ELSE '' END, 'Ingreso por aprobacion en Sala de Espera'),
        FALSE,
        CURRENT_TIMESTAMP,
        COALESCE(v_usuario_creacion_solicitud, p_usuario_revision),
        p_usuario_revision
    );

    -- Marcar como aprobado en inventario_pendientes
    UPDATE inventario_pendientes
    SET estado = 2,
        producto_id = v_producto_id,
        proveedor_id = v_proveedor_id,
        descripcion_lote = v_descripcion_lote,
        fecha_vencimiento = v_fecha_vencimiento,
        fecha_revision = CURRENT_TIMESTAMP,
        usuario_revision = p_usuario_revision
    WHERE inventario_pendiente_id = p_inventario_pendiente_id;
END;
$$;
