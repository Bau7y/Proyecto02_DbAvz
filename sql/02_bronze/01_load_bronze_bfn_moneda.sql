-- =============================================================================
-- sql/02_bronze/01_load_bronze_bfn_moneda.sql
-- Objetivo    : Cargar bronze.bfn_moneda desde operacional.moneda de forma
--               incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 02_ctl_funciones.sql (ctl.fn_row_hash)
-- Marca agua  : — (detección de cambios por dwh_row_hash, sin marca de agua)
-- Esperado    : 4 filas en la carga inicial; 0 en la segunda corrida
-- Nota        : La fuente no tiene fecha de modificación: se calcula SHA-256 de la
--               fila y solo se agrega una versión nueva si la clave (id_moneda) no
--               existe en Bronze o si el hash cambió respecto a su última versión.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_bfn_moneda()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
BEGIN
    INSERT INTO bronze.bfn_moneda (id_moneda, codigo_iso, nombre, es_base, dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        -- 1) Fuente con hash de fila
        SELECT x.*,
               ctl.fn_row_hash(
                   x.id_moneda::text,
                   x.codigo_iso::text,
                   x.nombre::text,
                   x.es_base::text) AS dwh_row_hash
        FROM  (SELECT o.id_moneda,
               o.codigo_iso::varchar(5) AS codigo_iso,
               o.nombre::varchar(50) AS nombre,
               o.es_base
               FROM   operacional.moneda AS o) AS x
    ),
    ultima AS (
        -- 2) Última versión guardada de cada clave
        SELECT DISTINCT ON (id_moneda) id_moneda, dwh_row_hash
        FROM   bronze.bfn_moneda
        ORDER  BY id_moneda, dwh_bronze_id DESC
    )
    -- 3) Delta: clave nueva o hash distinto (append-only)
    SELECT d.id_moneda, d.codigo_iso, d.nombre, d.es_base, d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u ON u.id_moneda IS NOT DISTINCT FROM d.id_moneda
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY d.id_moneda;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_bfn_moneda();    -- 1ª vez: 4 filas
   CALL bronze.load_bfn_moneda();    -- 2ª vez: 0 filas nuevas
   SELECT count(*) AS filas FROM bronze.bfn_moneda;
*/
