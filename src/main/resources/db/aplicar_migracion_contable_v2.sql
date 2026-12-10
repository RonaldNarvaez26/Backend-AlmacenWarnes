-- SCRIPT CONSOLIDADO: MIGRACION CONTABLE V2 + TODOS LOS SPs ACTUALIZADOS
-- Ejecutar este unico archivo en pgAdmin / DBeaver / psql sobre AlmacenWarnes
BEGIN;

-- ============================================================================
-- ARCHIVO: migracion_contable_v2.sql
-- ============================================================================
-- ============================================================================================
-- MIGRACIÓN CONTABLE Y DE CONTROL INTERNO V2 — ALMACÉN WARNES
-- Ejecutar sobre PostgreSQL (AlmacenWarnes) ANTES de desplegar/reiniciar el Backend.
-- Incluye:
--   1. Ampliación de todas las columnas monetarias/numéricas a NUMERIC(14,2)
--   2. Columna motivo_anulacion VARCHAR(255) en Ventas
--   3. Ampliación de descripcion en Entradas y Salidas a VARCHAR(100)
--   4. Unificación de Conceptos Grupo 4: código 5 = 'Otro' (sin código 6)
--   5. Eliminación de SPs legacy incompatibles (sp_movimiento_anular, sp_movimiento_extra_venta_registrar)
-- ============================================================================================

-- 1. Ampliación de columnas NUMERIC a NUMERIC(14,2)
ALTER TABLE detalles_ventas       ALTER COLUMN precio_unitario   TYPE NUMERIC(14,2);
ALTER TABLE detalles_ventas       ALTER COLUMN cantidad          TYPE NUMERIC(14,2);
ALTER TABLE entradas              ALTER COLUMN monto             TYPE NUMERIC(14,2);
ALTER TABLE inventario            ALTER COLUMN precio_descuento  TYPE NUMERIC(14,2);
ALTER TABLE inventario_pendientes ALTER COLUMN precio_compra     TYPE NUMERIC(14,2);
ALTER TABLE inventario_pendientes ALTER COLUMN precio_venta      TYPE NUMERIC(14,2);
ALTER TABLE lotes                 ALTER COLUMN precio_lote       TYPE NUMERIC(14,2);
ALTER TABLE lotes                 ALTER COLUMN costo_unitario    TYPE NUMERIC(14,2);
ALTER TABLE movimientos           ALTER COLUMN monto             TYPE NUMERIC(14,2);
ALTER TABLE productos             ALTER COLUMN precio_compra     TYPE NUMERIC(14,2);
ALTER TABLE productos             ALTER COLUMN precio_venta      TYPE NUMERIC(14,2);
ALTER TABLE reportes              ALTER COLUMN monto_base        TYPE NUMERIC(14,2);
ALTER TABLE reportes              ALTER COLUMN monto_entradas    TYPE NUMERIC(14,2);
ALTER TABLE reportes              ALTER COLUMN monto_salidas     TYPE NUMERIC(14,2);
ALTER TABLE reportes              ALTER COLUMN utilidad          TYPE NUMERIC(14,2);
ALTER TABLE reportes              ALTER COLUMN monto_final       TYPE NUMERIC(14,2);
ALTER TABLE reportes              ALTER COLUMN diferencia_arqueo TYPE NUMERIC(14,2);
ALTER TABLE salidas               ALTER COLUMN monto             TYPE NUMERIC(14,2);
ALTER TABLE sesiones              ALTER COLUMN monto_inicial     TYPE NUMERIC(14,2);
ALTER TABLE ventas                ALTER COLUMN precio_total      TYPE NUMERIC(14,2);
ALTER TABLE ventas                ALTER COLUMN cobro_qr          TYPE NUMERIC(14,2);
ALTER TABLE ventas                ALTER COLUMN cobro_efectivo    TYPE NUMERIC(14,2);
ALTER TABLE ventas                ALTER COLUMN cobro_tarjeta     TYPE NUMERIC(14,2);
ALTER TABLE ventas                ALTER COLUMN monto_recibido    TYPE NUMERIC(14,2);
ALTER TABLE ventas                ALTER COLUMN cambio            TYPE NUMERIC(14,2);

-- 2. Motivo obligatorio de anulación en Ventas
ALTER TABLE ventas ADD COLUMN IF NOT EXISTS motivo_anulacion VARCHAR(255);

-- 3. Ampliación de descripción en Entradas y Salidas (para reportes de compras a proveedores y consolidados)
ALTER TABLE entradas ALTER COLUMN descripcion TYPE VARCHAR(100);
ALTER TABLE salidas  ALTER COLUMN descripcion TYPE VARCHAR(100);

-- 4. Conceptos Grupo 4 (Métodos de Pago): 5 = 'Otro', sin código 6
UPDATE conceptos
SET descripcion = 'Otro', marca_baja = FALSE
WHERE grupo_id = 4 AND codigo = 5;

INSERT INTO conceptos (grupo_id, codigo, descripcion, marca_baja, fecha_creacion, usuario_creacion)
SELECT 4, 5, 'Otro', FALSE, CURRENT_TIMESTAMP, 1
WHERE NOT EXISTS (SELECT 1 FROM conceptos WHERE grupo_id = 4 AND codigo = 5);

DELETE FROM conceptos WHERE grupo_id = 4 AND codigo = 6;

-- 5. Eliminación de SPs legacy incompatibles de spLibroMayor
DROP PROCEDURE IF EXISTS sp_movimiento_anular(VARCHAR, INT, TEXT, INT, BOOLEAN, TEXT);
DROP PROCEDURE IF EXISTS sp_movimiento_anular(VARCHAR, INT, VARCHAR, INT, BOOLEAN, TEXT);
DROP PROCEDURE IF EXISTS sp_movimiento_extra_venta_registrar(INT, INT, INT, INT, NUMERIC, VARCHAR, INT, INT, INT);
DROP PROCEDURE IF EXISTS sp_movimiento_extra_venta_registrar(INT, INT, INT, INT, DECIMAL, VARCHAR, INT, INT, INT);

-- ============================================================================
-- ARCHIVO: spClientes\spClientesListar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     LISTADO DE CLIENTES CON BÚSQUEDA Y TOTAL DE COMPRAS REALIZADAS
-- ============================================================================================
CREATE OR REPLACE FUNCTION sp_clientes_listar(
    p_busqueda VARCHAR DEFAULT NULL,
    p_estado VARCHAR DEFAULT 'ACTIVOS' -- 'ACTIVOS', 'BAJAS', 'TODOS'
)
RETURNS TABLE (
    cliente_id INT,
    nit VARCHAR(20),
    nombres VARCHAR(50),
    apellidos VARCHAR(50),
    nombre_razon_social VARCHAR(50),
    telefono VARCHAR(20),
    marca_baja BOOLEAN,
    fecha_creacion TIMESTAMP,
    fecha_modificacion TIMESTAMP,
    total_compras BIGINT,
    monto_total_comprado NUMERIC(14,2)
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
DECLARE
    v_busqueda_limpia VARCHAR := NULLIF(TRIM(p_busqueda), '');
    v_estado_limpio VARCHAR := UPPER(COALESCE(TRIM(p_estado), 'ACTIVOS'));
BEGIN
    RETURN QUERY
    SELECT 
        c.cliente_id,
        c.nit,
        c.nombres,
        c.apellidos,
        c.nombre_razon_social,
        c.telefono,
        c.marca_baja,
        c.fecha_creacion,
        c.fecha_modificacion,
        COUNT(v.venta_id)::BIGINT AS total_compras,
        COALESCE(SUM(CASE WHEN v.estado = 2 THEN v.precio_total ELSE 0 END), 0)::NUMERIC(14,2) AS monto_total_comprado
    FROM Clientes c
    LEFT JOIN Ventas v ON v.cliente_id = c.cliente_id AND v.marca_baja = false
    WHERE 
        (
            v_estado_limpio = 'TODOS'
            OR (v_estado_limpio = 'ACTIVOS' AND c.marca_baja = false)
            OR (v_estado_limpio = 'BAJAS' AND c.marca_baja = true)
        )
        AND (
            v_busqueda_limpia IS NULL
            OR c.nit ILIKE '%' || v_busqueda_limpia || '%'
            OR c.nombres ILIKE '%' || v_busqueda_limpia || '%'
            OR c.apellidos ILIKE '%' || v_busqueda_limpia || '%'
            OR c.nombre_razon_social ILIKE '%' || v_busqueda_limpia || '%'
            OR c.telefono ILIKE '%' || v_busqueda_limpia || '%'
        )
    GROUP BY 
        c.cliente_id,
        c.nit,
        c.nombres,
        c.apellidos,
        c.nombre_razon_social,
        c.telefono,
        c.marca_baja,
        c.fecha_creacion,
        c.fecha_modificacion
    ORDER BY c.fecha_creacion DESC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spInventario\spInventarioIngresoDirectoSupervisor.sql
-- ============================================================================
DROP PROCEDURE IF EXISTS spInventarioIngresoDirectoSupervisor(INT, INT, VARCHAR, VARCHAR, VARCHAR, INT, VARCHAR, INT, DECIMAL, DECIMAL, DECIMAL, DATE, INT);
DROP PROCEDURE IF EXISTS spInventarioIngresoDirectoSupervisor(INT, INT, VARCHAR, VARCHAR, VARCHAR, INT, VARCHAR, INT, DECIMAL, DECIMAL, DECIMAL, DATE, INT, INT);

CREATE OR REPLACE PROCEDURE spInventarioIngresoDirectoSupervisor(
    p_producto_id INT, 
    p_categoria_id INT, 
    p_nombre_producto VARCHAR(100),
    p_codigo_barras VARCHAR(100), 
    p_codigo_interno VARCHAR(10), 
    p_proveedor_id INT,
    p_descripcion_lote VARCHAR(100), 
    p_stock_ingresado INT, 
    p_precio_lote NUMERIC(14,2),
    p_precio_compra NUMERIC(14,2), 
    p_precio_venta NUMERIC(14,2), 
    p_fecha_vencimiento DATE,
    p_usuario_creacion INT,
    p_sucursal_id INT DEFAULT 1
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_nuevo_lote_id INT;
    v_sucursal_id INT := COALESCE(p_sucursal_id, 1);
    v_stock_anterior INT := 0;
    v_stock_resultante INT := 0;
BEGIN
    -- Si no viene producto_id pero viene codigo_barras no vacio, buscar coincidencia
    IF p_producto_id IS NULL AND p_codigo_barras IS NOT NULL AND TRIM(p_codigo_barras) <> '' THEN
        SELECT producto_id INTO p_producto_id 
        FROM productos 
        WHERE codigo_barras = TRIM(p_codigo_barras) AND marca_baja = FALSE 
        LIMIT 1;
    END IF;

    -- Si aun es NULL, buscar por codigo_interno
    IF p_producto_id IS NULL AND p_codigo_interno IS NOT NULL THEN
        SELECT producto_id INTO p_producto_id
        FROM productos
        WHERE codigo_interno = p_codigo_interno AND marca_baja = FALSE
        LIMIT 1;
    END IF;

    -- Insertar o actualizar producto garantizando NOT NULL en codigo_barras segun esquema original
    IF p_producto_id IS NULL THEN
        INSERT INTO productos 
            (categoria_id, codigo_barras, nombre_producto, codigo_interno, precio_compra, precio_venta, estado, fecha_creacion, usuario_creacion, marca_baja)
        VALUES 
            (p_categoria_id, COALESCE(NULLIF(TRIM(p_codigo_barras), ''), p_codigo_interno), p_nombre_producto, p_codigo_interno, p_precio_compra, p_precio_venta, 1, CURRENT_TIMESTAMP, p_usuario_creacion, FALSE)
        RETURNING producto_id INTO p_producto_id;
    ELSE
        IF p_codigo_barras IS NOT NULL AND TRIM(p_codigo_barras) <> '' AND EXISTS (
            SELECT 1 FROM productos 
            WHERE codigo_barras = TRIM(p_codigo_barras) AND producto_id <> p_producto_id AND marca_baja = FALSE
        ) THEN
            RAISE EXCEPTION 'El codigo de barras % ya pertenece a otro producto distinto.', p_codigo_barras;
        END IF;

        UPDATE productos
        SET nombre_producto = p_nombre_producto, 
            categoria_id = p_categoria_id, 
            codigo_barras = COALESCE(NULLIF(TRIM(p_codigo_barras), ''), codigo_barras),
            precio_compra = p_precio_compra, 
            precio_venta = p_precio_venta, 
            fecha_modificacion = CURRENT_TIMESTAMP, 
            usuario_modificacion = p_usuario_creacion
        WHERE producto_id = p_producto_id AND marca_baja = FALSE;
    END IF;

    INSERT INTO lotes
        (proveedor_id, descripcion, cantidad, precio_lote, costo_unitario, fecha_vencimiento, fecha_creacion, usuario_creacion, marca_baja)
    VALUES
        (p_proveedor_id, 
         COALESCE(p_descripcion_lote, 'Lote ' || p_codigo_interno), 
         p_stock_ingresado, 
         COALESCE(p_precio_lote, p_precio_compra * p_stock_ingresado), 
         p_precio_compra, 
         p_fecha_vencimiento, 
         CURRENT_TIMESTAMP, 
         p_usuario_creacion, 
         FALSE)
    RETURNING lote_id INTO v_nuevo_lote_id;

    -- Calcular stock previo del producto en la sucursal antes de asentar el nuevo lote
    SELECT COALESCE(SUM(stock), 0) INTO v_stock_anterior
    FROM inventario
    WHERE producto_id = p_producto_id AND sucursal_id = v_sucursal_id AND marca_baja = FALSE;

    v_stock_resultante := v_stock_anterior + p_stock_ingresado;

    INSERT INTO inventario
        (sucursal_id, lote_id, producto_id, stock, en_descuento, fecha_creacion, usuario_creacion, marca_baja)
    VALUES
        (v_sucursal_id, v_nuevo_lote_id, p_producto_id, p_stock_ingresado, FALSE, CURRENT_TIMESTAMP, p_usuario_creacion, FALSE);

    -- Registrar movimiento en kardex historial_inventario (Tipo 1: Ingreso)
    INSERT INTO historial_inventario (
        sucursal_id, producto_id, tipo_movimiento,
        stock_anterior, stock_resultante,
        descripcion, marca_baja, fecha_creacion,
        usuario_creacion, usuario_autorizacion
    ) VALUES (
        v_sucursal_id, p_producto_id, 1, -- 1 = Ingreso
        v_stock_anterior, v_stock_resultante,
        COALESCE('Ingreso directo - ' || p_descripcion_lote, 'Ingreso directo de lote'),
        FALSE, CURRENT_TIMESTAMP,
        p_usuario_creacion, p_usuario_creacion
    );

    -- Registrar en inventario_pendientes con estado 2 (Aprobado) para auditoria y trazabilidad historica
    INSERT INTO inventario_pendientes (
        sucursal_id,
        producto_id,
        nombre_producto,
        codigo_barras,
        codigo_interno,
        categoria_id,
        precio_compra,
        precio_venta,
        stock_ingresado,
        estado,
        marca_baja,
        fecha_creacion,
        usuario_creacion,
        fecha_revision,
        usuario_revision,
        proveedor_id,
        descripcion_lote,
        fecha_vencimiento,
        observacion_revision
    ) VALUES (
        v_sucursal_id,
        p_producto_id,
        p_nombre_producto,
        COALESCE(NULLIF(TRIM(p_codigo_barras), ''), p_codigo_interno),
        p_codigo_interno,
        p_categoria_id,
        p_precio_compra,
        p_precio_venta,
        p_stock_ingresado,
        2, -- 2 = Aprobado (Conceptos Grupo 7)
        FALSE,
        CURRENT_TIMESTAMP,
        p_usuario_creacion,
        CURRENT_TIMESTAMP,
        p_usuario_creacion,
        p_proveedor_id,
        COALESCE(p_descripcion_lote, 'Lote ' || p_codigo_interno),
        p_fecha_vencimiento,
        'Ingreso directo aprobado por Supervisor/Propietario'
    );
END;
$$;

-- ============================================================================
-- ARCHIVO: spInventario\spInventarioLotesListar.sql
-- ============================================================================
DROP FUNCTION IF EXISTS spInventarioLotesListar();
DROP FUNCTION IF EXISTS spInventarioLotesListar(VARCHAR);
DROP FUNCTION IF EXISTS spInventarioLotesListar(VARCHAR, INT);

CREATE OR REPLACE FUNCTION spInventarioLotesListar(
    p_estado VARCHAR DEFAULT 'ACTIVOS',
    p_sucursal_id INT DEFAULT NULL
)
RETURNS TABLE (
    inventario_id INT,
    stock INT,
    en_descuento BOOLEAN,
    precio_descuento NUMERIC(14,2),
    producto_id INT,
    codigo_interno VARCHAR,
    codigo_barras VARCHAR,
    nombre_producto VARCHAR,
    precio_venta NUMERIC(14,2),
    estado_producto INT,
    lote_id INT,
    descripcion_lote VARCHAR,
    costo_unitario NUMERIC(14,2),
    fecha_vencimiento DATE,
    proveedor_id INT,
    nombre_proveedor VARCHAR,
    dias_para_vencer INT,
    marca_baja BOOLEAN,
    sucursal_id INT,
    codigo_sucursal VARCHAR,
    ciudad_sucursal VARCHAR
) AS $$
#variable_conflict use_column
DECLARE
    v_estado VARCHAR := UPPER(COALESCE(TRIM(p_estado), 'ACTIVOS'));
BEGIN
    RETURN QUERY
    SELECT
        i.inventario_id,
        i.stock,
        i.en_descuento,
        i.precio_descuento,
        p.producto_id,
        p.codigo_interno,
        p.codigo_barras,
        p.nombre_producto,
        p.precio_venta,
        p.estado AS estado_producto,
        l.lote_id,
        l.descripcion AS descripcion_lote,
        l.costo_unitario,
        l.fecha_vencimiento,
        l.proveedor_id,
        COALESCE(pr.nombre_empresa, 'Compra Directa')::VARCHAR AS nombre_proveedor,
        CASE
            WHEN l.fecha_vencimiento IS NOT NULL THEN (l.fecha_vencimiento - CURRENT_DATE)::INT
            ELSE NULL
        END AS dias_para_vencer,
        i.marca_baja,
        i.sucursal_id,
        s.codigo_interno::VARCHAR AS codigo_sucursal,
        s.ciudad::VARCHAR AS ciudad_sucursal
    FROM inventario i
    INNER JOIN productos p ON i.producto_id = p.producto_id
    INNER JOIN lotes l ON i.lote_id = l.lote_id
    INNER JOIN sucursales s ON i.sucursal_id = s.sucursal_id
    LEFT JOIN proveedores pr ON l.proveedor_id = pr.proveedor_id
    WHERE (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id)
      AND (
          v_estado = 'TODOS'
          OR (v_estado = 'ACTIVOS' AND i.marca_baja = FALSE AND l.marca_baja = FALSE)
          OR (v_estado IN ('INACTIVOS', 'BAJA', 'DADOS_DE_BAJA') AND (i.marca_baja = TRUE OR l.marca_baja = TRUE))
      )
    ORDER BY l.fecha_vencimiento ASC NULLS LAST, i.inventario_id DESC;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- ARCHIVO: spInventario\spInventarioPendientesAprobar.sql
-- ============================================================================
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

-- ============================================================================
-- ARCHIVO: spInventario\spProductosListarCatalogo.sql
-- ============================================================================
DROP FUNCTION IF EXISTS spProductosListarCatalogo();
DROP FUNCTION IF EXISTS spProductosListarCatalogo(VARCHAR);
DROP FUNCTION IF EXISTS spProductosListarCatalogo(VARCHAR, INT);

CREATE OR REPLACE FUNCTION spProductosListarCatalogo(
    p_estado VARCHAR DEFAULT 'ACTIVOS',
    p_sucursal_id INT DEFAULT NULL
)
RETURNS TABLE (
    producto_id INT,
    codigo_interno VARCHAR,
    codigo_barras VARCHAR,
    nombre_producto VARCHAR,
    categoria_id INT,
    categoria_nombre VARCHAR,
    precio_compra NUMERIC(14,2),
    precio_venta NUMERIC(14,2),
    estado INT,
    stock_total_acumulado BIGINT,
    marca_baja BOOLEAN
) AS $$
#variable_conflict use_column
DECLARE
    v_estado VARCHAR := UPPER(COALESCE(TRIM(p_estado), 'ACTIVOS'));
BEGIN
    RETURN QUERY
    SELECT
        p.producto_id,
        p.codigo_interno,
        p.codigo_barras,
        p.nombre_producto,
        p.categoria_id,
        COALESCE(c.descripcion, 'General')::VARCHAR AS categoria_nombre,
        p.precio_compra,
        p.precio_venta,
        p.estado,
        COALESCE(SUM(CASE WHEN i.marca_baja = FALSE THEN i.stock ELSE 0 END), 0)::BIGINT AS stock_total_acumulado,
        p.marca_baja
    FROM productos p
    LEFT JOIN conceptos c 
        ON c.grupo_id = 2 
       AND c.codigo = p.categoria_id 
       AND c.marca_baja = FALSE
    LEFT JOIN inventario i 
        ON p.producto_id = i.producto_id 
       AND (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id)
    WHERE (
        v_estado = 'TODOS'
        OR (v_estado = 'ACTIVOS' AND p.marca_baja = FALSE)
        OR (v_estado IN ('INACTIVOS', 'BAJA', 'DADOS_DE_BAJA') AND p.marca_baja = TRUE)
    )
    AND (
        p_sucursal_id IS NULL
        OR EXISTS (
            SELECT 1 FROM inventario inv 
            WHERE inv.producto_id = p.producto_id 
              AND inv.sucursal_id = p_sucursal_id
        )
    )
    GROUP BY 
        p.producto_id, 
        p.codigo_interno, 
        p.codigo_barras, 
        p.nombre_producto, 
        p.categoria_id, 
        c.descripcion,
        p.precio_compra, 
        p.precio_venta, 
        p.estado,
        p.marca_baja
    ORDER BY p.nombre_producto ASC;
END;
$$ LANGUAGE plpgsql;

-- ============================================================================
-- ARCHIVO: spLibroMayor\fnLibroMayorConsultar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Antigravity / Almacen Warnes
-- DESCRIPCION:     CONSULTA DE MOVIMIENTOS Y BAJAS DEL LIBRO MAYOR CON FILTROS AVANZADOS
--                  (SUCURSAL, FECHAS, HORAS, CAJERO, PRODUCTO, TIPO, METODO, BAJAS)
-- ============================================================================================
DROP FUNCTION IF EXISTS fn_libro_mayor_consultar(INT, DATE, DATE, BOOLEAN, INT, INT);
DROP FUNCTION IF EXISTS fn_libro_mayor_consultar(INT, DATE, DATE, TIME, TIME, INT, INT, INT, INT, BOOLEAN);

CREATE OR REPLACE FUNCTION fn_libro_mayor_consultar(
    p_sucursal_id INT DEFAULT NULL,
    p_fecha_inicio DATE DEFAULT CURRENT_DATE,
    p_fecha_fin DATE DEFAULT CURRENT_DATE,
    p_hora_inicio TIME DEFAULT NULL,
    p_hora_fin TIME DEFAULT NULL,
    p_cajero_id INT DEFAULT NULL,
    p_producto_id INT DEFAULT NULL,
    p_tipo_movimiento INT DEFAULT NULL,
    p_metodo_movimiento INT DEFAULT NULL,
    p_incluir_bajas BOOLEAN DEFAULT TRUE
)
RETURNS TABLE (
    referencia_id VARCHAR,
    fecha_hora TIMESTAMP,
    origen VARCHAR,
    tipo_movimiento INT,
    tipo VARCHAR,
    metodo_movimiento INT,
    metodo VARCHAR,
    categoria_id INT,
    categoria VARCHAR,
    detalle VARCHAR,
    monto NUMERIC(14,2),
    marca_baja BOOLEAN,
    sucursal_id INT,
    sucursal_nombre VARCHAR,
    cajero_id INT,
    cajero_nombre VARCHAR,
    productos_resumen VARCHAR
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    WITH movimientos_totales AS (
        -- 1. VENTAS COMERCIALES (ORIGEN: VENTA)
        SELECT
            ('VNT-' || LPAD(v.venta_id::text, 4, '0'))::VARCHAR AS referencia_id,
            v.fecha_creacion AS fecha_hora,
            'VENTA'::VARCHAR AS origen,
            1 AS tipo_movimiento, -- 1 = ENTRADA
            'ENTRADA'::VARCHAR AS tipo,
            v.metodo_venta AS metodo_movimiento,
            COALESCE(UPPER(cm.descripcion), 'EFECTIVO')::VARCHAR AS metodo,
            1 AS categoria_id, -- 1 = Venta Comercial
            'Venta Comercial'::VARCHAR AS categoria,
            ('Venta #' || v.venta_id || ' - ' || COALESCE(cl.nombre_razon_social, 'Sin Cliente'))::VARCHAR AS detalle,
            v.precio_total::NUMERIC(14,2) AS monto,
            (v.marca_baja OR v.estado = 3) AS marca_baja,
            v.sucursal_id AS sucursal_id,
            COALESCE(s.codigo_interno || ' (' || s.ciudad || ')', 'Sucursal #' || v.sucursal_id)::VARCHAR AS sucursal_nombre,
            v.usuario_creacion AS cajero_id,
            COALESCE(u.nombres || ' ' || u.apellidos, u.usuario, 'Usuario #' || v.usuario_creacion)::VARCHAR AS cajero_nombre,
            COALESCE(
                (
                    SELECT string_agg(p.nombre_producto || ' (x' || dv.cantidad::int || ')', ', ')
                    FROM Detalles_Ventas dv
                    JOIN Productos p ON dv.producto_id = p.producto_id
                    WHERE dv.venta_id = v.venta_id
                ),
                'Sin detalle de productos'
            )::VARCHAR AS productos_resumen
        FROM Ventas v
        LEFT JOIN Sucursales s ON v.sucursal_id = s.sucursal_id
        LEFT JOIN Usuarios u ON v.usuario_creacion = u.usuario_id
        LEFT JOIN Clientes cl ON v.cliente_id = cl.cliente_id
        LEFT JOIN Conceptos cm ON v.metodo_venta = cm.codigo AND cm.grupo_id = 4 AND cm.marca_baja = false
        WHERE (p_sucursal_id IS NULL OR p_sucursal_id <= 0 OR v.sucursal_id = p_sucursal_id)
          AND (p_fecha_inicio IS NULL OR v.fecha_creacion::DATE >= p_fecha_inicio)
          AND (p_fecha_fin IS NULL OR v.fecha_creacion::DATE <= p_fecha_fin)
          AND (p_hora_inicio IS NULL OR v.fecha_creacion::TIME >= p_hora_inicio)
          AND (p_hora_fin IS NULL OR v.fecha_creacion::TIME <= p_hora_fin)
          AND (p_cajero_id IS NULL OR p_cajero_id <= 0 OR v.usuario_creacion = p_cajero_id)
          AND (p_producto_id IS NULL OR p_producto_id <= 0 OR EXISTS (
              SELECT 1 FROM Detalles_Ventas dv2
              WHERE dv2.venta_id = v.venta_id AND dv2.producto_id = p_producto_id
          ))
          AND (p_incluir_bajas = TRUE OR (v.marca_baja = FALSE AND v.estado <> 3))
          AND (p_tipo_movimiento IS NULL OR p_tipo_movimiento <= 0 OR p_tipo_movimiento = 1)
          AND (p_metodo_movimiento IS NULL OR p_metodo_movimiento <= 0 OR v.metodo_venta = p_metodo_movimiento)

        UNION ALL

        -- 2. MOVIMIENTOS EXTRA-VENTA (ORIGEN: EXTRA_VENTA)
        SELECT
            ('MOV-' || LPAD(m.movimiento_id::text, 4, '0'))::VARCHAR AS referencia_id,
            m.fecha_creacion AS fecha_hora,
            'EXTRA_VENTA'::VARCHAR AS origen,
            m.tipo_movimiento AS tipo_movimiento,
            CASE WHEN m.tipo_movimiento = 1 THEN 'ENTRADA' ELSE 'SALIDA' END::VARCHAR AS tipo,
            m.metodo_movimiento AS metodo_movimiento,
            COALESCE(UPPER(cm.descripcion), 'EFECTIVO')::VARCHAR AS metodo,
            m.tipo_movimiento AS categoria_id,
            CASE 
                WHEN ct.descripcion IS NOT NULL THEN ct.descripcion
                WHEN m.tipo_movimiento = 1 THEN 'Ingreso Extraordinario'
                ELSE 'Gasto Operativo'
            END::VARCHAR AS categoria,
            m.detalle::VARCHAR AS detalle,
            m.monto::NUMERIC(14,2) AS monto,
            m.marca_baja AS marca_baja,
            COALESCE(m.sucursal_id, u.sucursal_id, 1) AS sucursal_id,
            COALESCE(s.codigo_interno || ' (' || s.ciudad || ')', 'Sucursal')::VARCHAR AS sucursal_nombre,
            m.usuario_creacion AS cajero_id,
            COALESCE(u.nombres || ' ' || u.apellidos, u.usuario, 'Usuario #' || m.usuario_creacion)::VARCHAR AS cajero_nombre,
            'Movimiento Extra-Venta'::VARCHAR AS productos_resumen
        FROM Movimientos m
        LEFT JOIN Usuarios u ON m.usuario_creacion = u.usuario_id
        LEFT JOIN Sucursales s ON COALESCE(m.sucursal_id, u.sucursal_id) = s.sucursal_id
        LEFT JOIN Conceptos cm ON m.metodo_movimiento = cm.codigo AND cm.grupo_id = 4 AND cm.marca_baja = false
        LEFT JOIN Conceptos ct ON m.tipo_movimiento = ct.codigo AND ct.grupo_id = 6 AND ct.marca_baja = false
        WHERE (p_sucursal_id IS NULL OR p_sucursal_id <= 0 OR COALESCE(m.sucursal_id, u.sucursal_id) = p_sucursal_id)
          AND (p_fecha_inicio IS NULL OR m.fecha_creacion::DATE >= p_fecha_inicio)
          AND (p_fecha_fin IS NULL OR m.fecha_creacion::DATE <= p_fecha_fin)
          AND (p_hora_inicio IS NULL OR m.fecha_creacion::TIME >= p_hora_inicio)
          AND (p_hora_fin IS NULL OR m.fecha_creacion::TIME <= p_hora_fin)
          AND (p_cajero_id IS NULL OR p_cajero_id <= 0 OR m.usuario_creacion = p_cajero_id)
          AND (p_producto_id IS NULL OR p_producto_id <= 0) -- Si se filtra por producto específico, los extra-venta se excluyen
          AND (p_incluir_bajas = TRUE OR m.marca_baja = FALSE)
          AND (p_tipo_movimiento IS NULL OR p_tipo_movimiento <= 0 OR m.tipo_movimiento = p_tipo_movimiento)
          AND (p_metodo_movimiento IS NULL OR p_metodo_movimiento <= 0 OR m.metodo_movimiento = p_metodo_movimiento)
    )
    SELECT * FROM movimientos_totales
    ORDER BY fecha_hora DESC, referencia_id DESC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spLibroMayor\fnLibroMayorResumen.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Antigravity / Almacen Warnes
-- DESCRIPCION:     RESUMEN CONSOLIDADO DEL LIBRO MAYOR CON FILTROS AVANZADOS
--                  (SUCURSAL, FECHAS, HORAS, CAJERO, PRODUCTO)
-- ============================================================================================
DROP FUNCTION IF EXISTS fn_libro_mayor_resumen(INT, DATE, DATE);
DROP FUNCTION IF EXISTS fn_libro_mayor_resumen(INT, DATE, DATE, TIME, TIME, INT, INT);

CREATE OR REPLACE FUNCTION fn_libro_mayor_resumen(
    p_sucursal_id INT DEFAULT NULL,
    p_fecha_inicio DATE DEFAULT CURRENT_DATE,
    p_fecha_fin DATE DEFAULT CURRENT_DATE,
    p_hora_inicio TIME DEFAULT NULL,
    p_hora_fin TIME DEFAULT NULL,
    p_cajero_id INT DEFAULT NULL,
    p_producto_id INT DEFAULT NULL
)
RETURNS TABLE (
    total_ventas_qr NUMERIC(14,2),
    total_ventas_efectivo NUMERIC(14,2),
    total_ventas_tarjeta NUMERIC(14,2),
    total_ventas NUMERIC(14,2),
    total_entradas_extra NUMERIC(14,2),
    total_salidas_extra NUMERIC(14,2),
    total_entradas NUMERIC(14,2),
    total_salidas NUMERIC(14,2),
    total_bajas_monto NUMERIC(14,2),
    cantidad_bajas INT,
    saldo_neto NUMERIC(14,2)
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_ventas_qr NUMERIC(14,2) := 0;
    v_ventas_efectivo NUMERIC(14,2) := 0;
    v_ventas_tarjeta NUMERIC(14,2) := 0;
    v_ventas_total NUMERIC(14,2) := 0;

    v_extra_entradas NUMERIC(14,2) := 0;
    v_extra_salidas NUMERIC(14,2) := 0;

    v_bajas_ventas_monto NUMERIC(14,2) := 0;
    v_bajas_ventas_cant INT := 0;

    v_bajas_movs_monto NUMERIC(14,2) := 0;
    v_bajas_movs_cant INT := 0;

    v_total_entradas NUMERIC(14,2) := 0;
    v_total_salidas NUMERIC(14,2) := 0;
    v_total_bajas_monto NUMERIC(14,2) := 0;
    v_cantidad_bajas INT := 0;
    v_saldo_neto NUMERIC(14,2) := 0;
BEGIN
    -- 1. Ventas Activas (no anuladas ni dadas de baja)
    SELECT
        COALESCE(SUM(v.cobro_qr), 0),
        COALESCE(SUM(v.cobro_efectivo), 0),
        COALESCE(SUM(v.cobro_tarjeta), 0),
        COALESCE(SUM(v.precio_total), 0)
    INTO
        v_ventas_qr,
        v_ventas_efectivo,
        v_ventas_tarjeta,
        v_ventas_total
    FROM Ventas v
    WHERE (p_sucursal_id IS NULL OR p_sucursal_id <= 0 OR v.sucursal_id = p_sucursal_id)
      AND (p_fecha_inicio IS NULL OR v.fecha_creacion::DATE >= p_fecha_inicio)
      AND (p_fecha_fin IS NULL OR v.fecha_creacion::DATE <= p_fecha_fin)
      AND (p_hora_inicio IS NULL OR v.fecha_creacion::TIME >= p_hora_inicio)
      AND (p_hora_fin IS NULL OR v.fecha_creacion::TIME <= p_hora_fin)
      AND (p_cajero_id IS NULL OR p_cajero_id <= 0 OR v.usuario_creacion = p_cajero_id)
      AND (p_producto_id IS NULL OR p_producto_id <= 0 OR EXISTS (
          SELECT 1 FROM Detalles_Ventas dv WHERE dv.venta_id = v.venta_id AND dv.producto_id = p_producto_id
      ))
      AND v.marca_baja = FALSE
      AND v.estado <> 3;

    -- 2. Ventas Dadas de Baja / Anuladas
    SELECT
        COALESCE(SUM(v.precio_total), 0),
        COUNT(*)::INT
    INTO
        v_bajas_ventas_monto,
        v_bajas_ventas_cant
    FROM Ventas v
    WHERE (p_sucursal_id IS NULL OR p_sucursal_id <= 0 OR v.sucursal_id = p_sucursal_id)
      AND (p_fecha_inicio IS NULL OR v.fecha_creacion::DATE >= p_fecha_inicio)
      AND (p_fecha_fin IS NULL OR v.fecha_creacion::DATE <= p_fecha_fin)
      AND (p_hora_inicio IS NULL OR v.fecha_creacion::TIME >= p_hora_inicio)
      AND (p_hora_fin IS NULL OR v.fecha_creacion::TIME <= p_hora_fin)
      AND (p_cajero_id IS NULL OR p_cajero_id <= 0 OR v.usuario_creacion = p_cajero_id)
      AND (p_producto_id IS NULL OR p_producto_id <= 0 OR EXISTS (
          SELECT 1 FROM Detalles_Ventas dv WHERE dv.venta_id = v.venta_id AND dv.producto_id = p_producto_id
      ))
      AND (v.marca_baja = TRUE OR v.estado = 3);

    -- 3. Movimientos Extra-Venta Activos (sólo si no se filtra por producto específico)
    IF p_producto_id IS NULL OR p_producto_id <= 0 THEN
        SELECT
            COALESCE(SUM(CASE WHEN m.tipo_movimiento = 1 THEN m.monto ELSE 0 END), 0),
            COALESCE(SUM(CASE WHEN m.tipo_movimiento = 2 THEN m.monto ELSE 0 END), 0)
        INTO
            v_extra_entradas,
            v_extra_salidas
        FROM Movimientos m
        LEFT JOIN Usuarios u ON m.usuario_creacion = u.usuario_id
        WHERE (p_sucursal_id IS NULL OR p_sucursal_id <= 0 OR COALESCE(m.sucursal_id, u.sucursal_id) = p_sucursal_id)
          AND (p_fecha_inicio IS NULL OR m.fecha_creacion::DATE >= p_fecha_inicio)
          AND (p_fecha_fin IS NULL OR m.fecha_creacion::DATE <= p_fecha_fin)
          AND (p_hora_inicio IS NULL OR m.fecha_creacion::TIME >= p_hora_inicio)
          AND (p_hora_fin IS NULL OR m.fecha_creacion::TIME <= p_hora_fin)
          AND (p_cajero_id IS NULL OR p_cajero_id <= 0 OR m.usuario_creacion = p_cajero_id)
          AND m.marca_baja = FALSE;

        -- 4. Movimientos Extra-Venta Dados de Baja
        SELECT
            COALESCE(SUM(m.monto), 0),
            COUNT(*)::INT
        INTO
            v_bajas_movs_monto,
            v_bajas_movs_cant
        FROM Movimientos m
        LEFT JOIN Usuarios u ON m.usuario_creacion = u.usuario_id
        WHERE (p_sucursal_id IS NULL OR p_sucursal_id <= 0 OR COALESCE(m.sucursal_id, u.sucursal_id) = p_sucursal_id)
          AND (p_fecha_inicio IS NULL OR m.fecha_creacion::DATE >= p_fecha_inicio)
          AND (p_fecha_fin IS NULL OR m.fecha_creacion::DATE <= p_fecha_fin)
          AND (p_hora_inicio IS NULL OR m.fecha_creacion::TIME >= p_hora_inicio)
          AND (p_hora_fin IS NULL OR m.fecha_creacion::TIME <= p_hora_fin)
          AND (p_cajero_id IS NULL OR p_cajero_id <= 0 OR m.usuario_creacion = p_cajero_id)
          AND m.marca_baja = TRUE;
    END IF;

    -- Cálculos consolidados
    v_total_entradas := v_ventas_total + v_extra_entradas;
    v_total_salidas := v_extra_salidas;
    v_total_bajas_monto := v_bajas_ventas_monto + v_bajas_movs_monto;
    v_cantidad_bajas := v_bajas_ventas_cant + v_bajas_movs_cant;
    v_saldo_neto := v_total_entradas - v_total_salidas;

    RETURN QUERY SELECT
        v_ventas_qr,
        v_ventas_efectivo,
        v_ventas_tarjeta,
        v_ventas_total,
        v_extra_entradas,
        v_extra_salidas,
        v_total_entradas,
        v_total_salidas,
        v_total_bajas_monto,
        v_cantidad_bajas,
        v_saldo_neto;
END;
$$;

-- ============================================================================
-- ARCHIVO: spMovimientos\fnMovimientosListar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     LISTAR MOVIMIENTOS DE CAJA CON FILTROS DINAMICOS Y ESTADO DE CONSOLIDACION
-- ============================================================================================
DROP FUNCTION IF EXISTS fn_movimientos_listar(INT, INT, BOOLEAN, INT, INT, DATE, DATE);
DROP FUNCTION IF EXISTS fn_movimientos_listar(INT, INT, BOOLEAN, INT, INT, DATE, DATE, VARCHAR);

CREATE OR REPLACE FUNCTION fn_movimientos_listar(
    p_sucursal_id INT DEFAULT NULL,
    p_reporte_id INT DEFAULT NULL,
    p_solo_pendientes BOOLEAN DEFAULT FALSE,
    p_tipo_movimiento INT DEFAULT NULL,
    p_usuario_id INT DEFAULT NULL,
    p_fecha_desde DATE DEFAULT NULL,
    p_fecha_hasta DATE DEFAULT NULL,
    p_estado VARCHAR DEFAULT NULL -- 'PENDIENTES', 'CONSOLIDADOS', NULL/'TODOS'
)
RETURNS TABLE (
    movimiento_id INT,
    reporte_id INT,
    monto NUMERIC(14,2),
    tipo_movimiento INT,
    descripcion_tipo VARCHAR,
    metodo_movimiento INT,
    descripcion_metodo VARCHAR,
    detalle VARCHAR,
    usuario_creacion INT,
    nombre_usuario VARCHAR,
    rol_usuario INT,
    sucursal_id INT,
    fecha_creacion TIMESTAMP,
    requiere_consolidacion BOOLEAN
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT
        m.movimiento_id,
        m.reporte_id,
        m.monto,
        m.tipo_movimiento,
        ct.descripcion::VARCHAR AS descripcion_tipo,
        m.metodo_movimiento,
        cm.descripcion::VARCHAR AS descripcion_metodo,
        m.detalle::VARCHAR,
        m.usuario_creacion,
        (u.nombres || ' ' || u.apellidos)::VARCHAR AS nombre_usuario,
        u.rol_id AS rol_usuario,
        m.sucursal_id,
        m.fecha_creacion,
        (
            m.reporte_id IS NULL
            AND (
                u.rol_id <> 1
                OR NOT EXISTS (
                    SELECT 1
                    FROM Sesiones s
                    WHERE s.usuario_id = m.usuario_creacion
                      AND s.hora_sesion_cerrada IS NULL
                      AND s.marca_baja = false
                      AND m.fecha_creacion >= s.hora_sesion_abierta
                )
            )
        ) AS requiere_consolidacion
    FROM Movimientos m
    INNER JOIN Usuarios u
            ON m.usuario_creacion = u.usuario_id
    LEFT JOIN Conceptos ct
           ON m.tipo_movimiento = ct.codigo
          AND ct.grupo_id = 6
          AND ct.marca_baja = false
    LEFT JOIN Conceptos cm
           ON m.metodo_movimiento = cm.codigo
          AND cm.grupo_id = 4
          AND cm.marca_baja = false
    WHERE m.marca_baja = false
      AND (p_sucursal_id IS NULL OR m.sucursal_id = p_sucursal_id)
      AND (p_reporte_id IS NULL OR m.reporte_id = p_reporte_id)
      AND (
            (p_estado IS NULL AND (p_solo_pendientes = false OR m.reporte_id IS NULL))
            OR (UPPER(p_estado) = 'PENDIENTES' AND m.reporte_id IS NULL)
            OR (UPPER(p_estado) = 'CONSOLIDADOS' AND m.reporte_id IS NOT NULL)
            OR (UPPER(p_estado) = 'TODOS')
          )
      AND (p_tipo_movimiento IS NULL OR m.tipo_movimiento = p_tipo_movimiento)
      AND (p_usuario_id IS NULL OR m.usuario_creacion = p_usuario_id)
      AND (p_fecha_desde IS NULL OR m.fecha_creacion::DATE >= p_fecha_desde)
      AND (p_fecha_hasta IS NULL OR m.fecha_creacion::DATE <= p_fecha_hasta)
    ORDER BY m.fecha_creacion DESC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spMovimientos\spMovimientosConsolidar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     CONSOLIDA UNO O VARIOS MOVIMIENTOS DE CAJA PENDIENTES (ADMINISTRATIVOS O DE
--                  TURNOS CERRADOS SIN ARQUEO) GENERANDO UN REPORTE EN LIBRO MAYOR
-- ============================================================================================
CREATE OR REPLACE PROCEDURE sp_movimientos_consolidar(
    p_sucursal_id INT,
    p_movimiento_ids INT[],
    p_usuario_id INT,
    INOUT p_nuevo_reporte_id INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_fecha_inicio    TIMESTAMP;
    v_fecha_fin       TIMESTAMP := CURRENT_TIMESTAMP;
    v_total_entradas  NUMERIC(14,2) := 0;
    v_total_salidas   NUMERIC(14,2) := 0;
    v_cantidad        INT := 0;
    v_mov             RECORD;
BEGIN
    IF p_movimiento_ids IS NULL OR COALESCE(array_length(p_movimiento_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Debe seleccionar al menos un movimiento pendiente para consolidar.';
    END IF;

    -- Bloquear movimientos válidos pertenecientes a la sucursal y sin reporte previo
    SELECT
        COUNT(*),
        MIN(m.fecha_creacion)
    INTO v_cantidad, v_fecha_inicio
    FROM Movimientos m
    WHERE m.movimiento_id = ANY(p_movimiento_ids)
      AND m.sucursal_id = p_sucursal_id
      AND m.reporte_id IS NULL
      AND m.marca_baja = false;

    IF v_cantidad = 0 THEN
        RAISE EXCEPTION 'No se encontraron movimientos pendientes válidos en la sucursal seleccionada.';
    END IF;

    -- Crear cabecera del Reporte administrativo/consolidado
    INSERT INTO Reportes (
        sucursal_id, periodo, fecha_inicio, fecha_fin,
        monto_base, monto_entradas, monto_salidas, utilidad,
        datos_snapshot, marca_baja, fecha_creacion, usuario_creacion
    )
    VALUES (
        p_sucursal_id,
        'Administrativo',
        v_fecha_inicio,
        v_fecha_fin,
        NULL,
        0,
        0,
        0,
        jsonb_build_object(
            'tipo', 'ConsolidacionMovimientos',
            'cantidadMovimientos', v_cantidad
        ),
        false,
        v_fecha_fin,
        p_usuario_id
    )
    RETURNING reporte_id INTO p_nuevo_reporte_id;

    -- Registrar cada movimiento en Entradas / Salidas respetando su método y detalle
    FOR v_mov IN
        SELECT
            m.movimiento_id,
            m.monto,
            m.tipo_movimiento,
            m.metodo_movimiento,
            COALESCE(NULLIF(TRIM(m.detalle), ''), 'Movimiento de caja') AS detalle
        FROM Movimientos m
        WHERE m.movimiento_id = ANY(p_movimiento_ids)
          AND m.sucursal_id = p_sucursal_id
          AND m.reporte_id IS NULL
          AND m.marca_baja = false
        ORDER BY m.fecha_creacion ASC
        FOR UPDATE
    LOOP
        IF v_mov.tipo_movimiento = 1 THEN
            INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
            VALUES (p_nuevo_reporte_id, v_mov.metodo_movimiento, v_mov.monto, LEFT(v_mov.detalle, 100), false);
            v_total_entradas := v_total_entradas + v_mov.monto;
        ELSIF v_mov.tipo_movimiento = 2 THEN
            INSERT INTO Salidas (reporte_id, tipo_salida, monto, descripcion, marca_baja)
            VALUES (p_nuevo_reporte_id, v_mov.metodo_movimiento, v_mov.monto, LEFT(v_mov.detalle, 100), false);
            v_total_salidas := v_total_salidas + v_mov.monto;
        END IF;

        UPDATE Movimientos
        SET
            reporte_id           = p_nuevo_reporte_id,
            fecha_modificacion   = v_fecha_fin,
            usuario_modificacion = p_usuario_id
        WHERE movimiento_id = v_mov.movimiento_id;
    END LOOP;

    -- Actualizar totales finales en Reportes
    UPDATE Reportes
    SET
        monto_entradas = v_total_entradas::NUMERIC(14,2),
        monto_salidas  = v_total_salidas::NUMERIC(14,2),
        utilidad       = (v_total_entradas - v_total_salidas)::NUMERIC(14,2)
    WHERE reporte_id = p_nuevo_reporte_id;
END;
$$;

-- ============================================================================
-- ARCHIVO: spMovimientos\spMovimientosInsertar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     REGISTRAR UN MOVIMIENTO DE CAJA (ENTRADA O SALIDA) PENDIENTE DE ARQUEO
-- ============================================================================================
CREATE OR REPLACE PROCEDURE sp_movimientos_insertar(
    p_sucursal_id INT,
    p_monto NUMERIC(14,2),
    p_tipo_movimiento INT,      -- Grupo 6: 1=Entrada, 2=Salida
    p_metodo_movimiento INT,    -- Grupo 4: 1=Efectivo, 2=QR, 3=Tarjeta, 4=Mixto, 5=Otro
    p_detalle VARCHAR(40),
    p_usuario_creacion INT,
    INOUT p_nuevo_movimiento_id INT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_sucursal_id IS NULL OR p_sucursal_id <= 0 THEN
        RAISE EXCEPTION 'Debe especificar una sucursal válida para registrar el movimiento.';
    END IF;

    IF p_monto <= 0 THEN
        RAISE EXCEPTION 'El monto del movimiento debe ser mayor a 0.';
    END IF;

    IF p_tipo_movimiento NOT IN (1, 2) THEN
        RAISE EXCEPTION 'Tipo de movimiento inválido (%). Use 1 (Entrada) o 2 (Salida).', p_tipo_movimiento;
    END IF;

    INSERT INTO Movimientos (
        sucursal_id, reporte_id, monto, tipo_movimiento, metodo_movimiento,
        detalle, marca_baja, fecha_creacion, usuario_creacion
    )
    VALUES (
        p_sucursal_id, NULL, p_monto, p_tipo_movimiento, p_metodo_movimiento,
        TRIM(p_detalle), false, CURRENT_TIMESTAMP, p_usuario_creacion
    )
    RETURNING movimiento_id INTO p_nuevo_movimiento_id;
END;
$$;

-- ============================================================================
-- ARCHIVO: spMovimientos\spMovimientosModificar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     MODIFICAR UN MOVIMIENTO DE CAJA ANTES DE QUE SEA SELLADO EN UN ARQUEO
-- ============================================================================================
CREATE OR REPLACE PROCEDURE sp_movimientos_modificar(
    p_movimiento_id INT,
    p_monto NUMERIC(14,2),
    p_tipo_movimiento INT,
    p_metodo_movimiento INT,
    p_detalle VARCHAR(40),
    p_usuario_modificacion INT
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_monto IS NOT NULL AND p_monto <= 0 THEN
        RAISE EXCEPTION 'El monto del movimiento debe ser mayor a 0.';
    END IF;

    UPDATE Movimientos
    SET
        monto                = COALESCE(p_monto, monto),
        tipo_movimiento      = COALESCE(p_tipo_movimiento, tipo_movimiento),
        metodo_movimiento    = COALESCE(p_metodo_movimiento, metodo_movimiento),
        detalle              = COALESCE(TRIM(p_detalle), detalle),
        fecha_modificacion   = CURRENT_TIMESTAMP,
        usuario_modificacion = p_usuario_modificacion
    WHERE movimiento_id = p_movimiento_id
      AND reporte_id IS NULL
      AND marca_baja = false;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Movimiento no encontrado, dado de baja o ya sellado en un arqueo (ID: %).', p_movimiento_id;
    END IF;
END;
$$;

-- ============================================================================
-- ARCHIVO: spProveedor\spProveedorCatalogoProductos.sql
-- ============================================================================
CREATE OR REPLACE FUNCTION spProveedorCatalogoProductos(p_proveedor_id INT)
RETURNS TABLE (
    producto_id INT,
    codigo_interno VARCHAR(10),
    codigo_barras VARCHAR(100),
    nombre_producto VARCHAR(100),
    categoria_nombre VARCHAR(100),
    precio_compra NUMERIC(14,2),
    precio_venta NUMERIC(14,2),
    estado_producto INT,
    stock_actual BIGINT,
    total_lotes_recibidos BIGINT,
    fecha_ultima_entrega TIMESTAMP
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
BEGIN
    RETURN QUERY
    SELECT
        pr.producto_id,
        pr.codigo_interno,
        pr.codigo_barras,
        pr.nombre_producto,
        COALESCE(c.descripcion, 'General')::VARCHAR(100) AS categoria_nombre,
        pr.precio_compra,
        pr.precio_venta,
        pr.estado AS estado_producto,
        COALESCE(SUM(i.stock), 0)::BIGINT AS stock_actual,
        COUNT(DISTINCT l.lote_id)::BIGINT AS total_lotes_recibidos,
        MAX(l.fecha_creacion) AS fecha_ultima_entrega
    FROM lotes l
    JOIN inventario i ON i.lote_id = l.lote_id AND i.marca_baja = FALSE
    JOIN productos pr ON pr.producto_id = i.producto_id AND pr.marca_baja = FALSE
    LEFT JOIN conceptos c ON c.codigo = pr.categoria_id AND c.grupo_id = 2 AND c.marca_baja = FALSE
    WHERE l.proveedor_id = p_proveedor_id
      AND l.marca_baja = FALSE
    GROUP BY pr.producto_id, pr.codigo_interno, pr.codigo_barras, pr.nombre_producto, c.descripcion, pr.precio_compra, pr.precio_venta, pr.estado
    ORDER BY pr.nombre_producto ASC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spProveedor\spProveedorHistorialLotes.sql
-- ============================================================================
CREATE OR REPLACE FUNCTION spProveedorHistorialLotes(
    p_proveedor_id INT,
    p_filtro_estado VARCHAR DEFAULT 'todos'
)
RETURNS TABLE (
    lote_id INT,
    descripcion VARCHAR(100),
    producto_id INT,
    nombre_producto VARCHAR(100),
    codigo_interno VARCHAR(10),
    cantidad_inicial INT,
    stock_actual INT,
    costo_unitario NUMERIC(14,2),
    precio_lote NUMERIC(14,2),
    fecha_vencimiento DATE,
    dias_para_vencer INT,
    estado_caducidad VARCHAR(20),
    fecha_ingreso TIMESTAMP
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
DECLARE
    v_filtro VARCHAR := LOWER(COALESCE(TRIM(p_filtro_estado), 'todos'));
BEGIN
    RETURN QUERY
    SELECT
        l.lote_id,
        l.descripcion,
        pr.producto_id,
        pr.nombre_producto,
        pr.codigo_interno,
        l.cantidad AS cantidad_inicial,
        COALESCE(i.stock, 0)::INT AS stock_actual,
        l.costo_unitario,
        l.precio_lote,
        l.fecha_vencimiento,
        CASE 
            WHEN l.fecha_vencimiento IS NULL THEN NULL
            ELSE (l.fecha_vencimiento - CURRENT_DATE)::INT
        END AS dias_para_vencer,
        CASE
            WHEN l.fecha_vencimiento IS NULL THEN 'NO_PERECEDERO'
            WHEN (l.fecha_vencimiento - CURRENT_DATE) < 0 THEN 'VENCIDO'
            WHEN (l.fecha_vencimiento - CURRENT_DATE) <= 7 THEN 'CRITICO'
            WHEN (l.fecha_vencimiento - CURRENT_DATE) <= 14 THEN 'PROXIMO'
            ELSE 'VIGENTE'
        END::VARCHAR(20) AS estado_caducidad,
        l.fecha_creacion AS fecha_ingreso
    FROM lotes l
    LEFT JOIN inventario i ON i.lote_id = l.lote_id AND i.marca_baja = FALSE
    LEFT JOIN productos pr ON pr.producto_id = i.producto_id AND pr.marca_baja = FALSE
    WHERE l.proveedor_id = p_proveedor_id
      AND l.marca_baja = FALSE
      AND (
          v_filtro = 'todos'
          OR (v_filtro = 'activos' AND COALESCE(i.stock, 0) > 0)
          OR (v_filtro = 'proximos_vencer' AND COALESCE(i.stock, 0) > 0 AND l.fecha_vencimiento IS NOT NULL AND (l.fecha_vencimiento - CURRENT_DATE) <= 14 AND (l.fecha_vencimiento - CURRENT_DATE) >= 0)
          OR (v_filtro = 'vencidos' AND l.fecha_vencimiento IS NOT NULL AND (l.fecha_vencimiento - CURRENT_DATE) < 0)
      )
    ORDER BY 
        CASE WHEN l.fecha_vencimiento IS NULL THEN 1 ELSE 0 END,
        l.fecha_vencimiento ASC, 
        l.lote_id DESC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spProveedor\spProveedorKpiResumen.sql
-- ============================================================================
DROP FUNCTION IF EXISTS spProveedorKpiResumen();
DROP FUNCTION IF EXISTS spProveedorKpiResumen(INT);

CREATE OR REPLACE FUNCTION spProveedorKpiResumen(p_sucursal_id INT DEFAULT NULL)
RETURNS TABLE (
    total_proveedores_activos BIGINT,
    proveedores_alertas_vencimiento BIGINT,
    total_productos_abastecidos BIGINT,
    total_lotes_activos BIGINT,
    valor_total_inventario NUMERIC(14,2)
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT
        -- 1. Total proveedores activos en sistema (filtrado por sucursal si corresponde)
        (SELECT COUNT(*) FROM proveedores 
         WHERE marca_baja = FALSE 
           AND (p_sucursal_id IS NULL OR sucursal_id = p_sucursal_id))::BIGINT AS total_proveedores_activos,

        -- 2. Proveedores con lotes proximos a vencer (caducidad <= 7 dias y stock > 0)
        (SELECT COUNT(DISTINCT l.proveedor_id)
         FROM lotes l
         JOIN inventario i ON i.lote_id = l.lote_id
         JOIN proveedores p ON p.proveedor_id = l.proveedor_id
         WHERE l.marca_baja = FALSE
           AND i.marca_baja = FALSE
           AND p.marca_baja = FALSE
           AND (p_sucursal_id IS NULL OR p.sucursal_id = p_sucursal_id)
           AND (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id)
           AND i.stock > 0
           AND l.fecha_vencimiento IS NOT NULL
           AND (l.fecha_vencimiento - CURRENT_DATE) <= 7)::BIGINT AS proveedores_alertas_vencimiento,

        -- 3. Total productos distintos abastecidos por proveedores activos
        (SELECT COUNT(DISTINCT i.producto_id)
         FROM inventario i
         JOIN lotes l ON i.lote_id = l.lote_id
         JOIN proveedores p ON p.proveedor_id = l.proveedor_id
         WHERE i.marca_baja = FALSE
           AND l.marca_baja = FALSE
           AND p.marca_baja = FALSE
           AND (p_sucursal_id IS NULL OR p.sucursal_id = p_sucursal_id)
           AND (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id))::BIGINT AS total_productos_abastecidos,

        -- 4. Total de lotes activos con stock > 0 de proveedores activos
        (SELECT COUNT(DISTINCT l.lote_id)
         FROM lotes l
         JOIN inventario i ON i.lote_id = l.lote_id
         JOIN proveedores p ON p.proveedor_id = l.proveedor_id
         WHERE l.marca_baja = FALSE
           AND i.marca_baja = FALSE
           AND p.marca_baja = FALSE
           AND (p_sucursal_id IS NULL OR p.sucursal_id = p_sucursal_id)
           AND (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id)
           AND i.stock > 0)::BIGINT AS total_lotes_activos,

        -- 5. Valor total de mercaderia activa abastecida (stock * costo_unitario)
        (SELECT COALESCE(SUM(i.stock * l.costo_unitario), 0)::NUMERIC(14,2)
         FROM inventario i
         JOIN lotes l ON i.lote_id = l.lote_id
         JOIN proveedores p ON p.proveedor_id = l.proveedor_id
         WHERE i.marca_baja = FALSE
           AND l.marca_baja = FALSE
           AND p.marca_baja = FALSE
           AND (p_sucursal_id IS NULL OR p.sucursal_id = p_sucursal_id)
           AND (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id)
           AND i.stock > 0)::NUMERIC(14,2) AS valor_total_inventario;
END;
$$;

-- ============================================================================
-- ARCHIVO: spProveedor\spProveedorListar.sql
-- ============================================================================
DROP FUNCTION IF EXISTS spProveedorListar(VARCHAR, VARCHAR, VARCHAR);
DROP FUNCTION IF EXISTS spProveedorListar(VARCHAR, VARCHAR, VARCHAR, INT);

CREATE OR REPLACE FUNCTION spProveedorListar(
    p_busqueda VARCHAR DEFAULT NULL,
    p_producto VARCHAR DEFAULT NULL,
    p_estado VARCHAR DEFAULT 'ACTIVOS',
    p_sucursal_id INT DEFAULT NULL
)
RETURNS TABLE (
    proveedor_id INT,
    sucursal_id INT,
    codigo_sucursal VARCHAR(10),
    ciudad_sucursal VARCHAR(50),
    nombre_empresa VARCHAR(50),
    nombre_contacto VARCHAR(50),
    numero_contacto VARCHAR(15),
    anotaciones VARCHAR(200),
    marca_baja BOOLEAN,
    fecha_creacion TIMESTAMP,
    total_productos BIGINT,
    total_lotes BIGINT,
    lotes_activos BIGINT,
    lotes_en_riesgo BIGINT,
    stock_total_acumulado BIGINT,
    valor_mercaderia NUMERIC(14,2)
)
LANGUAGE plpgsql
AS $$
#variable_conflict use_column
DECLARE
    v_busqueda_limpia VARCHAR := NULLIF(TRIM(p_busqueda), '');
    v_producto_limpio VARCHAR := NULLIF(TRIM(p_producto), '');
    v_estado_limpio VARCHAR := UPPER(COALESCE(TRIM(p_estado), 'ACTIVOS'));
BEGIN
    RETURN QUERY
    SELECT
        p.proveedor_id,
        p.sucursal_id,
        s.codigo_interno::VARCHAR(10) AS codigo_sucursal,
        s.ciudad::VARCHAR(50) AS ciudad_sucursal,
        p.nombre_empresa,
        p.nombre_contacto,
        p.numero_contacto,
        p.anotaciones,
        p.marca_baja,
        p.fecha_creacion,
        COUNT(DISTINCT i.producto_id)::BIGINT AS total_productos,
        COUNT(DISTINCT l.lote_id)::BIGINT AS total_lotes,
        COUNT(DISTINCT CASE WHEN i.stock > 0 THEN l.lote_id END)::BIGINT AS lotes_activos,
        COUNT(DISTINCT CASE 
            WHEN i.stock > 0 AND l.fecha_vencimiento IS NOT NULL AND (l.fecha_vencimiento - CURRENT_DATE) <= 7 
            THEN l.lote_id 
        END)::BIGINT AS lotes_en_riesgo,
        COALESCE(SUM(i.stock), 0)::BIGINT AS stock_total_acumulado,
        COALESCE(SUM(i.stock * l.costo_unitario), 0)::NUMERIC(14,2) AS valor_mercaderia
    FROM proveedores p
    LEFT JOIN sucursales s ON s.sucursal_id = p.sucursal_id
    LEFT JOIN lotes l ON l.proveedor_id = p.proveedor_id AND l.marca_baja = FALSE
    LEFT JOIN inventario i ON i.lote_id = l.lote_id AND i.marca_baja = FALSE 
         AND (p_sucursal_id IS NULL OR i.sucursal_id = p_sucursal_id)
    WHERE (
        v_estado_limpio = 'TODOS'
        OR (v_estado_limpio = 'ACTIVOS' AND p.marca_baja = FALSE)
        OR (v_estado_limpio IN ('INACTIVOS', 'BAJA') AND p.marca_baja = TRUE)
    )
      -- Filtro de Aislamiento estricto y directo por Sucursal
      AND (p_sucursal_id IS NULL OR p.sucursal_id = p_sucursal_id)
      -- Filtro por Empresa / Contacto / Anotaciones
      AND (
          v_busqueda_limpia IS NULL
          OR p.nombre_empresa ILIKE '%' || v_busqueda_limpia || '%'
          OR p.nombre_contacto ILIKE '%' || v_busqueda_limpia || '%'
          OR p.numero_contacto ILIKE '%' || v_busqueda_limpia || '%'
          OR p.anotaciones ILIKE '%' || v_busqueda_limpia || '%'
      )
      -- Filtro cruzado por Producto suministrado
      AND (
          v_producto_limpio IS NULL
          OR EXISTS (
              SELECT 1
              FROM lotes l2
              JOIN inventario i2 ON i2.lote_id = l2.lote_id AND i2.marca_baja = FALSE
                   AND (p_sucursal_id IS NULL OR i2.sucursal_id = p_sucursal_id)
              JOIN productos pr2 ON pr2.producto_id = i2.producto_id AND pr2.marca_baja = FALSE
              WHERE l2.proveedor_id = p.proveedor_id
                AND l2.marca_baja = FALSE
                AND (
                    pr2.nombre_producto ILIKE '%' || v_producto_limpio || '%'
                    OR pr2.codigo_interno ILIKE '%' || v_producto_limpio || '%'
                    OR pr2.codigo_barras ILIKE '%' || v_producto_limpio || '%'
                )
          )
      )
    GROUP BY
        p.proveedor_id,
        p.sucursal_id,
        s.codigo_interno,
        s.ciudad,
        p.nombre_empresa,
        p.nombre_contacto,
        p.numero_contacto,
        p.anotaciones,
        p.marca_baja,
        p.fecha_creacion
    ORDER BY p.nombre_empresa ASC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spReportes\fnArqueoResumenTurno.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     RESUMEN DEL TURNO ACTIVO DEL CAJERO (VENTAS + MOVIMIENTOS + FLAG ARQUEO)
-- ============================================================================================
DROP FUNCTION IF EXISTS fn_arqueo_resumen_turno(INT);

CREATE OR REPLACE FUNCTION fn_arqueo_resumen_turno(
    p_usuario_id INT
)
RETURNS TABLE (
    sesion_id INT,
    sucursal_id INT,
    hora_inicio_turno TIMESTAMP,
    monto_inicial NUMERIC(14,2),
    caja_habilitada BOOLEAN,
    conteo_ventas INT,
    total_ventas_efectivo NUMERIC(14,2),
    total_ventas_qr NUMERIC(14,2),
    total_ventas_tarjeta NUMERIC(14,2),
    total_ventas_general NUMERIC(14,2),
    total_movimientos_entrada NUMERIC(14,2),
    total_movimientos_salida NUMERIC(14,2),
    total_movimientos_entrada_efectivo NUMERIC(14,2),
    total_movimientos_salida_efectivo NUMERIC(14,2),
    cantidad_movimientos INT,
    requiere_arqueo BOOLEAN,
    movimientos_detalle JSONB,
    top_productos JSONB
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    WITH sesion_activa AS (
        SELECT
            s.sesion_id,
            u.sucursal_id,
            s.hora_sesion_abierta,
            s.monto_inicial::NUMERIC(14,2) AS monto_inicial
        FROM Sesiones s
        INNER JOIN Usuarios u ON s.usuario_id = u.usuario_id
        WHERE s.usuario_id = p_usuario_id
          AND s.hora_sesion_cerrada IS NULL
          AND s.marca_baja = false
        ORDER BY s.hora_sesion_abierta DESC
        LIMIT 1
    ),
    ventas_turno AS (
        SELECT
            COUNT(*)::INT                                     AS conteo,
            COALESCE(SUM(v.cobro_efectivo), 0)::NUMERIC(14,2) AS tot_efectivo,
            COALESCE(SUM(v.cobro_qr), 0)::NUMERIC(14,2)       AS tot_qr,
            COALESCE(SUM(v.cobro_tarjeta), 0)::NUMERIC(14,2)  AS tot_tarjeta,
            COALESCE(SUM(v.precio_total), 0)::NUMERIC(14,2)   AS tot_general
        FROM Ventas v
        CROSS JOIN sesion_activa sa
        WHERE v.usuario_creacion = p_usuario_id
          AND v.estado = 2 -- Finalizada / Aprobada
          AND v.marca_baja = false
          AND v.fecha_creacion BETWEEN sa.hora_sesion_abierta AND CURRENT_TIMESTAMP
    ),
    movs_filtrados AS (
        SELECT
            m.movimiento_id,
            m.tipo_movimiento,
            ct.descripcion AS descripcion_tipo,
            m.metodo_movimiento,
            cm.descripcion AS descripcion_metodo,
            m.monto,
            m.detalle,
            m.fecha_creacion
        FROM Movimientos m
        CROSS JOIN sesion_activa sa
        LEFT JOIN Conceptos ct ON m.tipo_movimiento   = ct.codigo AND ct.grupo_id = 6 AND ct.marca_baja = false
        LEFT JOIN Conceptos cm ON m.metodo_movimiento = cm.codigo AND cm.grupo_id = 4 AND cm.marca_baja = false
        WHERE m.usuario_creacion = p_usuario_id
          AND m.reporte_id IS NULL
          AND m.marca_baja = false
          AND m.fecha_creacion BETWEEN sa.hora_sesion_abierta AND CURRENT_TIMESTAMP
    ),
    movs_resumen AS (
        SELECT
            COALESCE(SUM(CASE WHEN tipo_movimiento = 1 THEN monto ELSE 0 END), 0)::NUMERIC(14,2) AS tot_entradas,
            COALESCE(SUM(CASE WHEN tipo_movimiento = 2 THEN monto ELSE 0 END), 0)::NUMERIC(14,2) AS tot_salidas,
            COALESCE(SUM(CASE WHEN tipo_movimiento = 1 AND metodo_movimiento = 1 THEN monto ELSE 0 END), 0)::NUMERIC(14,2) AS tot_entradas_efectivo,
            COALESCE(SUM(CASE WHEN tipo_movimiento = 2 AND metodo_movimiento = 1 THEN monto ELSE 0 END), 0)::NUMERIC(14,2) AS tot_salidas_efectivo,
            COUNT(*)::INT AS cant_movimientos,
            COALESCE(
                jsonb_agg(
                    jsonb_build_object(
                        'movimiento_id', movimiento_id,
                        'tipo_movimiento', tipo_movimiento,
                        'descripcion_tipo', descripcion_tipo,
                        'metodo_movimiento', metodo_movimiento,
                        'descripcion_metodo', descripcion_metodo,
                        'monto', monto,
                        'detalle', detalle,
                        'fecha_creacion', fecha_creacion
                    ) ORDER BY fecha_creacion ASC
                ),
                '[]'::JSONB
            ) AS detalle_json
        FROM movs_filtrados
    ),
    ranking_productos AS (
        SELECT
            p.nombre_producto AS producto,
            SUM(dv.cantidad) AS cantidad,
            SUM(dv.cantidad * dv.precio_unitario) AS subtotal
        FROM Detalles_Ventas dv
        INNER JOIN Ventas v    ON dv.venta_id = v.venta_id
        INNER JOIN Productos p ON dv.producto_id = p.producto_id
        CROSS JOIN sesion_activa sa
        WHERE v.usuario_creacion = p_usuario_id
          AND v.estado = 2
          AND v.marca_baja = false
          AND dv.marca_baja = false
          AND v.fecha_creacion BETWEEN sa.hora_sesion_abierta AND CURRENT_TIMESTAMP
        GROUP BY p.producto_id, p.nombre_producto
        ORDER BY SUM(dv.cantidad) DESC
        LIMIT 5
    )
    SELECT
        sa.sesion_id,
        sa.sucursal_id,
        sa.hora_sesion_abierta AS hora_inicio_turno,
        sa.monto_inicial,
        (sa.monto_inicial IS NOT NULL) AS caja_habilitada,
        vt.conteo              AS conteo_ventas,
        vt.tot_efectivo        AS total_ventas_efectivo,
        vt.tot_qr              AS total_ventas_qr,
        vt.tot_tarjeta         AS total_ventas_tarjeta,
        vt.tot_general         AS total_ventas_general,
        mr.tot_entradas        AS total_movimientos_entrada,
        mr.tot_salidas         AS total_movimientos_salida,
        mr.tot_entradas_efectivo AS total_movimientos_entrada_efectivo,
        mr.tot_salidas_efectivo  AS total_movimientos_salida_efectivo,
        mr.cant_movimientos    AS cantidad_movimientos,
        (sa.monto_inicial IS NOT NULL OR vt.conteo > 0 OR mr.cant_movimientos > 0) AS requiere_arqueo,
        mr.detalle_json        AS movimientos_detalle,
        COALESCE(
            (SELECT jsonb_agg(
                jsonb_build_object(
                    'producto', rp.producto,
                    'cantidad', rp.cantidad,
                    'subtotal', rp.subtotal
                )
            ) FROM ranking_productos rp),
            '[]'::JSONB
        ) AS top_productos
    FROM sesion_activa sa
    CROSS JOIN ventas_turno vt
    CROSS JOIN movs_resumen mr;
END;
$$;

-- ============================================================================
-- ARCHIVO: spReportes\fnReportesListar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     LISTAR REPORTES DE ARQUEO / CIERRES HISTORICOS (LIBRO MAYOR)
-- ============================================================================================

DROP FUNCTION IF EXISTS fn_reportes_listar(integer, character varying, date, date, integer);

CREATE OR REPLACE FUNCTION fn_reportes_listar(
    p_sucursal_id INT DEFAULT NULL,
    p_periodo VARCHAR DEFAULT NULL,
    p_fecha_desde DATE DEFAULT NULL,
    p_fecha_hasta DATE DEFAULT NULL,
    p_usuario_id INT DEFAULT NULL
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
    fecha_creacion TIMESTAMP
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
        r.fecha_creacion
    FROM Reportes r
    INNER JOIN Sucursales s ON r.sucursal_id = s.sucursal_id
    INNER JOIN Usuarios u   ON r.usuario_creacion = u.usuario_id
    WHERE r.marca_baja = false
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
            WHERE e.reporte_id = r.reporte_id AND e.marca_baja = false),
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
            WHERE sa.reporte_id = r.reporte_id AND sa.marca_baja = false),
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
    WHERE r.reporte_id = p_reporte_id
      AND r.marca_baja = false;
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

    -- 8. Insertar partidas de Entradas desglosadas por canal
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

    IF v_mov_entradas > 0 THEN
        INSERT INTO Entradas (reporte_id, tipo_entrada, monto, descripcion, marca_baja)
        VALUES (p_nuevo_reporte_id, 5, v_mov_entradas::NUMERIC(14,2), 'Movimientos de entrada del período', false);
    END IF;

    -- 9. Insertar partidas de Salidas desglosadas
    IF v_mov_salidas > 0 THEN
        INSERT INTO Salidas (reporte_id, tipo_salida, monto, descripcion, marca_baja)
        VALUES (p_nuevo_reporte_id, 5, v_mov_salidas::NUMERIC(14,2), 'Movimientos de salida del período', false);
    END IF;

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

    -- 5. Sellar SOLO los Movimientos de este cajero realizados durante este turno
    WITH sellados AS (
        UPDATE Movimientos m
        SET
            reporte_id           = p_nuevo_reporte_id,
            fecha_modificacion   = v_fecha_fin,
            usuario_modificacion = p_usuario_id
        WHERE m.usuario_creacion = p_usuario_id
          AND m.reporte_id IS NULL
          AND m.marca_baja = false
          AND m.fecha_creacion BETWEEN v_fecha_inicio AND v_fecha_fin
        RETURNING m.tipo_movimiento, m.monto
    )
    SELECT
        COALESCE(SUM(CASE WHEN tipo_movimiento = 1 THEN monto ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN tipo_movimiento = 2 THEN monto ELSE 0 END), 0)
    INTO v_mov_entradas, v_mov_salidas
    FROM sellados;

    -- 6. OPCION B: Insertar 1 fila consolidada en Entradas y/o Salidas por los Movimientos sellados
    IF v_mov_entradas > 0 THEN
        INSERT INTO Entradas (
            reporte_id, tipo_entrada, monto, descripcion, marca_baja
        )
        VALUES (
            p_nuevo_reporte_id,
            5, -- Grupo 4: 5 = Otro (el detalle por método queda en Movimientos)
            v_mov_entradas::NUMERIC(14,2),
            'Movimientos de entrada del turno',
            false
        );

        v_total_entradas := v_total_entradas + v_mov_entradas;
    END IF;

    IF v_mov_salidas > 0 THEN
        INSERT INTO Salidas (
            reporte_id, tipo_salida, monto, descripcion, marca_baja
        )
        VALUES (
            p_nuevo_reporte_id,
            5, -- Grupo 4: 5 = Otro
            v_mov_salidas::NUMERIC(14,2),
            'Movimientos de salida del turno',
            false
        );

        v_total_salidas := v_total_salidas + v_mov_salidas;
    END IF;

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
-- ARCHIVO: spSesiones\fnSesionesListar.sql
-- ============================================================================
DROP FUNCTION IF EXISTS fn_sesiones_listar(INT, INT, BOOLEAN, DATE, DATE, VARCHAR);

CREATE OR REPLACE FUNCTION fn_sesiones_listar(
    p_usuario_id INT DEFAULT NULL,
    p_sucursal_id INT DEFAULT NULL,
    p_solo_activas BOOLEAN DEFAULT NULL,
    p_fecha_desde DATE DEFAULT NULL,
    p_fecha_hasta DATE DEFAULT NULL,
    p_texto_busqueda VARCHAR DEFAULT NULL
)
RETURNS TABLE (
    sesion_id INT,
    usuario_id INT,
    usuario VARCHAR,
    nombre_completo VARCHAR,
    descripcion_rol VARCHAR,
    sucursal_id INT,
    codigo_sucursal VARCHAR,
    hora_sesion_abierta TIMESTAMP,
    hora_sesion_cerrada TIMESTAMP,
    duracion_sesion INT,
    esta_activa BOOLEAN,
    reporte_id INT,
    estado_arqueo VARCHAR,
    alerta_sin_arqueo BOOLEAN,
    monto_inicial NUMERIC(14,2),
    caja_habilitada BOOLEAN,
    conteo_ventas INT,
    habilitado_por_nombre VARCHAR
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT
        s.sesion_id,
        s.usuario_id,
        u.usuario::VARCHAR,
        (u.nombres || ' ' || u.apellidos)::VARCHAR AS nombre_completo,
        c.descripcion::VARCHAR AS descripcion_rol,
        u.sucursal_id,
        suc.codigo_interno::VARCHAR AS codigo_sucursal,
        s.hora_sesion_abierta,
        s.hora_sesion_cerrada,
        s.duracion_sesion,
        (s.hora_sesion_cerrada IS NULL) AS esta_activa,
        r.reporte_id,
        (
            CASE
                WHEN s.hora_sesion_cerrada IS NULL THEN 'Turno en curso'
                WHEN r.reporte_id IS NOT NULL      THEN 'Cerrada con arqueo'
                WHEN u.rol_id = 1 AND (s.monto_inicial IS NOT NULL OR act.tuvo_actividad) THEN 'Cerrada sin arqueo (con actividad)'
                ELSE 'Cerrada sin actividad'
            END
        )::VARCHAR AS estado_arqueo,
        (
            s.hora_sesion_cerrada IS NOT NULL
            AND r.reporte_id IS NULL
            AND u.rol_id = 1 -- Solo alerta sobre Cajeros
            AND (s.monto_inicial IS NOT NULL OR act.tuvo_actividad)
        ) AS alerta_sin_arqueo,
        s.monto_inicial,
        (s.monto_inicial IS NOT NULL) AS caja_habilitada,
        COALESCE(act.conteo_ventas, 0)::INT AS conteo_ventas,
        (CASE
            WHEN uh.usuario_id IS NOT NULL THEN (uh.nombres || ' ' || uh.apellidos)
            ELSE NULL
        END)::VARCHAR AS habilitado_por_nombre
    FROM Sesiones s
    INNER JOIN Usuarios u ON s.usuario_id = u.usuario_id
    LEFT JOIN Usuarios uh ON s.habilitado_por = uh.usuario_id
    LEFT JOIN Conceptos c
           ON u.rol_id = c.codigo AND c.grupo_id = 1 AND c.marca_baja = false
    LEFT JOIN Sucursales suc
           ON u.sucursal_id = suc.sucursal_id AND suc.marca_baja = false
    LEFT JOIN Reportes r
           ON r.usuario_creacion = s.usuario_id
          AND (r.fecha_inicio = s.hora_sesion_abierta OR date_trunc('second', r.fecha_inicio) = date_trunc('second', s.hora_sesion_abierta))
          AND r.marca_baja = false
    LEFT JOIN LATERAL (
        SELECT
            (SELECT COUNT(*)::INT
             FROM Ventas v
             WHERE v.usuario_creacion = s.usuario_id
               AND v.estado = 2
               AND v.marca_baja = false
               AND v.fecha_creacion BETWEEN s.hora_sesion_abierta AND COALESCE(s.hora_sesion_cerrada, CURRENT_TIMESTAMP)
            ) AS conteo_ventas,
            (
                EXISTS (
                    SELECT 1 FROM Ventas v
                    WHERE v.usuario_creacion = s.usuario_id
                      AND v.estado = 2
                      AND v.marca_baja = false
                      AND s.hora_sesion_cerrada IS NOT NULL
                      AND v.fecha_creacion BETWEEN s.hora_sesion_abierta AND s.hora_sesion_cerrada
                )
                OR EXISTS (
                    SELECT 1 FROM Movimientos m
                    WHERE m.usuario_creacion = s.usuario_id
                      AND m.marca_baja = false
                      AND s.hora_sesion_cerrada IS NOT NULL
                      AND m.fecha_creacion BETWEEN s.hora_sesion_abierta AND s.hora_sesion_cerrada
                )
            ) AS tuvo_actividad
    ) act ON true
    WHERE s.marca_baja = false
      AND (p_usuario_id IS NULL OR s.usuario_id = p_usuario_id)
      AND (p_sucursal_id IS NULL OR u.sucursal_id = p_sucursal_id)
      AND (
            p_solo_activas IS NULL
            OR (p_solo_activas = true  AND s.hora_sesion_cerrada IS NULL)
            OR (p_solo_activas = false AND s.hora_sesion_cerrada IS NOT NULL)
          )
      AND (p_fecha_desde IS NULL OR s.hora_sesion_abierta::DATE >= p_fecha_desde)
      AND (p_fecha_hasta IS NULL OR s.hora_sesion_abierta::DATE <= p_fecha_hasta)
      AND (
            p_texto_busqueda IS NULL
            OR u.usuario ILIKE '%' || p_texto_busqueda || '%'
            OR u.nombres ILIKE '%' || p_texto_busqueda || '%'
            OR u.apellidos ILIKE '%' || p_texto_busqueda || '%'
          )
    ORDER BY s.hora_sesion_abierta DESC;
END;
$$;

-- ============================================================================
-- ARCHIVO: spSesiones\fnSesionesObtenerActiva.sql
-- ============================================================================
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

-- ============================================================================
-- ARCHIVO: spSesiones\spSesionesAsignarMontoInicial.sql
-- ============================================================================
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

-- ============================================================================
-- ARCHIVO: spVentas\fnBuscarProducto.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     BUSCADOR ÁGIL PARA TERMINAL POS (CON O SIN STOCK)
-- ============================================================================================
CREATE OR REPLACE FUNCTION fn_pos_buscar_producto(
    p_sucursal_id INT,
    p_criterio VARCHAR -- Puede ser código de barras, código interno o parte del nombre
)
RETURNS TABLE (
    inventario_id INT,
    producto_id INT,
    codigo_barras VARCHAR,
    codigo_interno VARCHAR,
    nombre_producto VARCHAR,
    precio_venta NUMERIC(14,2),
    stock_disponible INT,
    en_descuento BOOLEAN,
    precio_descuento NUMERIC(14,2)
) 
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT 
        i.inventario_id,
        p.producto_id,
        p.codigo_barras,
        p.codigo_interno,
        p.nombre_producto,
        p.precio_venta,
        i.stock AS stock_disponible,
        i.en_descuento,
        i.precio_descuento
    FROM Inventario i
    INNER JOIN Productos p ON i.producto_id = p.producto_id
    WHERE i.sucursal_id = p_sucursal_id
      AND i.marca_baja = false
      AND p.marca_baja = false
      AND p.estado = 1 -- Solo productos Activos
      AND (
          p.codigo_barras = p_criterio 
          OR p.codigo_interno = p_criterio 
          OR p.nombre_producto ILIKE '%' || p_criterio || '%'
      )
    ORDER BY 
        i.stock DESC, -- Prioriza mostrar los lotes que sí tienen stock primero
        i.fecha_creacion ASC; -- PEPS (Primeros en entrar, primeros en salir)
END;
$$;

-- ============================================================================
-- ARCHIVO: spVentas\spVentasRegistrar.sql
-- ============================================================================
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

-- ============================================================================
-- ARCHIVO: spVentas\spVentasAnular.sql
-- ============================================================================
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

-- ============================================================================
-- ARCHIVO: spVentas\spVentasListar.sql
-- ============================================================================
-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez / Almacen Warnes
-- DESCRIPCION:     LISTA EL HISTORIAL DE VENTAS POR SUCURSAL CON FILTROS OPCIONALES
--                  Y CONSOLIDA SUS DETALLES EN FORMATO JSON
-- ============================================================================================
DROP FUNCTION IF EXISTS sp_ventas_listar(INT, DATE, INT, INT);
DROP FUNCTION IF EXISTS sp_ventas_listar(INT, DATE, INT, INT, INT);

CREATE OR REPLACE FUNCTION sp_ventas_listar(
    p_sucursal_id INT,
    p_fecha DATE DEFAULT NULL,
    p_metodo_venta INT DEFAULT NULL,
    p_estado INT DEFAULT NULL,
    p_usuario_id INT DEFAULT NULL
)
RETURNS TABLE (
    venta_id INT,
    sucursal_id INT,
    sucursal_nombre VARCHAR,
    estado INT,
    estado_nombre VARCHAR,
    precio_total NUMERIC(14,2),
    metodo_venta INT,
    metodo_venta_nombre VARCHAR,
    cobro_efectivo NUMERIC(14,2),
    cobro_qr NUMERIC(14,2),
    cobro_tarjeta NUMERIC(14,2),
    monto_recibido NUMERIC(14,2),
    cambio NUMERIC(14,2),
    cliente_id INT,
    cliente_nombre VARCHAR,
    cliente_nit VARCHAR,
    anulado_por INT,
    anulado_por_nombre VARCHAR,
    motivo_anulacion VARCHAR,
    fecha_creacion TIMESTAMP,
    usuario_creacion INT,
    cajero_nombre VARCHAR,
    detalles_json JSON
)
LANGUAGE plpgsql
AS $$
BEGIN
    RETURN QUERY
    SELECT 
        v.venta_id,
        v.sucursal_id,
        COALESCE(s.codigo_interno || ' - ' || s.ciudad, 'Sucursal #' || v.sucursal_id)::VARCHAR AS sucursal_nombre,
        v.estado,
        COALESCE(ce.descripcion, 'Desconocido')::VARCHAR AS estado_nombre,
        v.precio_total,
        v.metodo_venta,
        COALESCE(cm.descripcion, 'Desconocido')::VARCHAR AS metodo_venta_nombre,
        v.cobro_efectivo,
        v.cobro_qr,
        v.cobro_tarjeta,
        v.monto_recibido,
        v.cambio,
        v.cliente_id,
        COALESCE(c.nombre_razon_social, NULLIF(TRIM(c.nombres || ' ' || COALESCE(c.apellidos, '')), ''), 'Consumidor Final')::VARCHAR AS cliente_nombre,
        COALESCE(c.nit, '0')::VARCHAR AS cliente_nit,
        v.anulado_por,
        COALESCE(TRIM(ua.nombres || ' ' || COALESCE(ua.apellidos, '')), ua.usuario, '')::VARCHAR AS anulado_por_nombre,
        COALESCE(v.motivo_anulacion, '')::VARCHAR AS motivo_anulacion,
        v.fecha_creacion,
        v.usuario_creacion,
        COALESCE(TRIM(uc.nombres || ' ' || COALESCE(uc.apellidos, '')), uc.usuario, 'Cajero #' || v.usuario_creacion)::VARCHAR AS cajero_nombre,
        COALESCE(
            (
                SELECT json_agg(
                    json_build_object(
                        'detalle_venta_id', dv.detalle_venta_id,
                        'producto_id', dv.producto_id,
                        'inventario_id', dv.inventario_id,
                        'nombre_producto', p.nombre_producto,
                        'codigo_interno', p.codigo_interno,
                        'codigo_barras', p.codigo_barras,
                        'precio_unitario', dv.precio_unitario,
                        'cantidad', dv.cantidad,
                        'subtotal', (dv.cantidad * dv.precio_unitario)
                    )
                )
                FROM Detalles_Ventas dv
                INNER JOIN Productos p ON dv.producto_id = p.producto_id
                WHERE dv.venta_id = v.venta_id AND dv.marca_baja = false
            ),
            '[]'::json
        ) AS detalles_json
    FROM Ventas v
    INNER JOIN Sucursales s ON v.sucursal_id = s.sucursal_id
    INNER JOIN Usuarios uc ON v.usuario_creacion = uc.usuario_id
    LEFT JOIN Usuarios ua ON v.anulado_por = ua.usuario_id
    LEFT JOIN Clientes c ON v.cliente_id = c.cliente_id
    LEFT JOIN Conceptos ce ON ce.grupo_id = 5 AND ce.codigo = v.estado
    LEFT JOIN Conceptos cm ON cm.grupo_id = 4 AND cm.codigo = v.metodo_venta
    WHERE v.sucursal_id = p_sucursal_id
      AND v.marca_baja = false
      AND (p_fecha IS NULL OR DATE(v.fecha_creacion) = p_fecha)
      AND (p_metodo_venta IS NULL OR v.metodo_venta = p_metodo_venta)
      AND (p_estado IS NULL OR v.estado = p_estado)
      AND (p_usuario_id IS NULL OR v.usuario_creacion = p_usuario_id)
    ORDER BY v.fecha_creacion DESC;
END;
$$;

COMMIT;
