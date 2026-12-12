-- =============================================================================
-- sql/01_control/01_ctl_tablas.sql
-- Objetivo    : Objetos de control para la carga incremental.
-- Depende de  : 02_crear_esquemas.sql
-- Objetos     : ctl.control_carga  una marca de agua por proceso incremental
--               ctl.parametro      configuración (ruta de los archivos fuente)
--               ctl.seq_batch      identificador de lote (dwh_batch_id)
-- Nota        : Sin auditoría: no se guardan errores ni contadores de filas.
--               Cada procedimiento corre dentro de la transacción del CALL que
--               lo invoca; si algo falla, PostgreSQL revierte la carga y la
--               marca de agua juntas, así que no se pierden filas.
--               dwh_batch_id identifica qué lote tocó una fila; Gold lo usa
--               como marca de agua para leer de Silver solo lo que cambió
--               (cumple el papel de IdEjecucion del proyecto original).
-- =============================================================================
CREATE TABLE IF NOT EXISTS ctl.control_carga (
    proceso             varchar(60)  NOT NULL PRIMARY KEY,   -- '<esquema>.<tabla destino>'
    tabla_origen        varchar(128) NOT NULL,
    columna_marca       varchar(60)  NOT NULL,               -- columna que avanza la marca
    ultimo_valor        bigint       NOT NULL DEFAULT 0,
    fecha_ultima_carga  timestamp(0)
);

CREATE TABLE IF NOT EXISTS ctl.parametro (
    nombre       varchar(50)  NOT NULL PRIMARY KEY,
    valor        varchar(400) NOT NULL,
    descripcion  varchar(400)
);

CREATE SEQUENCE IF NOT EXISTS ctl.seq_batch AS bigint START 1;

-- Verificación (esperado: control_carga, parametro, seq_batch)
SELECT c.relname AS objeto, CASE c.relkind WHEN 'r' THEN 'tabla' WHEN 'S' THEN 'secuencia' END AS tipo
FROM   pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE  n.nspname = 'ctl' AND c.relkind IN ('r', 'S')
ORDER  BY c.relname;
