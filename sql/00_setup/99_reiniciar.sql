-- =============================================================================
-- sql/00_setup/99_reiniciar.sql
-- Objetivo    : Volver a cero para repetir la demo desde la carga inicial.
-- Ejecutar    : psql -U postgres -d bfn_medallion -f sql/00_setup/99_reiniciar.sql
--               y luego otra vez sql/instalar.sql
-- Nota        : Borra bronze, silver, gold, ctl y etl con todo su contenido
--               (tablas, procedimientos, marcas de agua). NO toca el esquema
--               operacional (la fuente), igual que el original no tocaba
--               BFN_Operacional. Para restaurar también la fuente, volver a
--               ejecutar 04_operacional_datos.sql.
-- =============================================================================
SET client_min_messages = warning;   -- oculta el detalle de objetos borrados

DROP SCHEMA IF EXISTS gold   CASCADE;
DROP SCHEMA IF EXISTS silver CASCADE;
DROP SCHEMA IF EXISTS bronze CASCADE;
DROP SCHEMA IF EXISTS etl    CASCADE;
DROP SCHEMA IF EXISTS ctl    CASCADE;

-- Verificación (esperado: solo operacional)
SELECT schema_name
FROM   information_schema.schemata
WHERE  schema_name IN ('operacional', 'bronze', 'silver', 'gold', 'ctl', 'etl')
ORDER  BY schema_name;
