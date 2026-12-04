-- ============================================================================================
-- AUTOR:           Ronald Narvaez Estevez
-- DESCRIPCION:     MIGRACION PARA SOPORTAR MONTO INICIAL EN SESIONES Y MONTO FINAL /
--                  DIFERENCIA DE ARQUEO EN REPORTES DE CAJA
-- ============================================================================================

-- 1. Columnas de apertura de caja en Sesiones
ALTER TABLE Sesiones
    ADD COLUMN IF NOT EXISTS monto_inicial DECIMAL(10,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS habilitado_por INT DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS fecha_habilitacion TIMESTAMP DEFAULT NULL;

-- 2. Columnas de cierre físico y diferencia en Reportes
ALTER TABLE Reportes
    ADD COLUMN IF NOT EXISTS monto_final DECIMAL(10,2) DEFAULT NULL,
    ADD COLUMN IF NOT EXISTS diferencia_arqueo DECIMAL(10,2) DEFAULT NULL;
