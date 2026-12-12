-- =============================================================================
-- sql/00_setup/01_crear_base.sql
-- Objetivo    : Crear la base bfn_medallion (si no existe).
-- Ejecutar    : conectado a la base "postgres":
--               psql -U postgres -d postgres -f sql/00_setup/01_crear_base.sql
-- Nota        : CREATE DATABASE no admite IF NOT EXISTS; se usa \gexec para que
--               el script sea re-ejecutable.
-- =============================================================================
SELECT 'CREATE DATABASE bfn_medallion ENCODING ''UTF8'' TEMPLATE template0'
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'bfn_medallion')\gexec
