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
