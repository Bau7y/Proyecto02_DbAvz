-- =============================================================================
-- sql/00_setup/02_crear_esquemas.sql
-- Objetivo    : Crear los esquemas de la solución dentro de bfn_medallion.
-- Ejecutar    : psql -U postgres -d bfn_medallion -f sql/00_setup/02_crear_esquemas.sql
-- Esquemas    : operacional  fuente (datos de BFN_Operacional.bak)
--               bronze       crudo, append-only, con hash por fila
--               silver       limpio, tipado, deduplicado y validado (V01–V15)
--               gold         modelo dimensional (dim_ / fact_)
--               ctl          marcas de agua, parámetros y funciones de apoyo
--               etl          orquestadores (load_bronze, load_silver, load_gold, load_all)
-- Nota        : No hay esquema de auditoría: el proyecto no registra errores
--               ni contadores de ejecución.
-- =============================================================================
CREATE SCHEMA IF NOT EXISTS operacional;
CREATE SCHEMA IF NOT EXISTS bronze;
CREATE SCHEMA IF NOT EXISTS silver;
CREATE SCHEMA IF NOT EXISTS gold;
CREATE SCHEMA IF NOT EXISTS ctl;
CREATE SCHEMA IF NOT EXISTS etl;

-- Verificación (esperado: 6 esquemas)
SELECT schema_name
FROM   information_schema.schemata
WHERE  schema_name IN ('operacional', 'bronze', 'silver', 'gold', 'ctl', 'etl')
ORDER  BY schema_name;
