-- =============================================================================
-- sql/02_bronze/02_load_bronze_bfn_tipo_transaccion.sql
-- Objetivo    : Cargar bronze.bfn_tipo_transaccion desde operacional.tipo_transaccion de forma
--               incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 02_ctl_funciones.sql (ctl.fn_row_hash)
-- Marca agua  : — (detección de cambios por dwh_row_hash, sin marca de agua)
-- Esperado    : 5 filas en la carga inicial; 0 en la segunda corrida
-- Nota        : La fuente no tiene fecha de modificación: se calcula SHA-256 de la
--               fila y solo se agrega una versión nueva si la clave (id_tipo_transaccion) no
--               existe en Bronze o si el hash cambió respecto a su última versión.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_bfn_tipo_transaccion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
BEGIN
    INSERT INTO bronze.bfn_tipo_transaccion (id_tipo_transaccion, codigo, nombre, requiere_destino, naturaleza_origen, naturaleza_destino, dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        -- 1) Fuente con hash de fila
        SELECT x.*,
               ctl.fn_row_hash(
                   x.id_tipo_transaccion::text,
                   x.codigo::text,
                   x.nombre::text,
                   x.requiere_destino::text,
                   x.naturaleza_origen::text,
                   x.naturaleza_destino::text) AS dwh_row_hash
        FROM  (SELECT o.id_tipo_transaccion,
               o.codigo::varchar(20) AS codigo,
               o.nombre::varchar(100) AS nombre,
               o.requiere_destino,
               o.naturaleza_origen::varchar(1) AS naturaleza_origen,
               o.naturaleza_destino::varchar(1) AS naturaleza_destino
               FROM   operacional.tipo_transaccion AS o) AS x
    ),
    ultima AS (
        -- 2) Última versión guardada de cada clave
        SELECT DISTINCT ON (id_tipo_transaccion) id_tipo_transaccion, dwh_row_hash
        FROM   bronze.bfn_tipo_transaccion
        ORDER  BY id_tipo_transaccion, dwh_bronze_id DESC
    )
    -- 3) Delta: clave nueva o hash distinto (append-only)
    SELECT d.id_tipo_transaccion, d.codigo, d.nombre, d.requiere_destino, d.naturaleza_origen, d.naturaleza_destino, d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u ON u.id_tipo_transaccion IS NOT DISTINCT FROM d.id_tipo_transaccion
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY d.id_tipo_transaccion;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_bfn_tipo_transaccion();    -- 1ª vez: 5 filas
   CALL bronze.load_bfn_tipo_transaccion();    -- 2ª vez: 0 filas nuevas
   SELECT count(*) AS filas FROM bronze.bfn_tipo_transaccion;
*/
