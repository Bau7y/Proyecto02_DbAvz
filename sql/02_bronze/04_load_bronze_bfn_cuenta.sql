-- =============================================================================
-- sql/02_bronze/04_load_bronze_bfn_cuenta.sql
-- Objetivo    : Cargar bronze.bfn_cuenta desde operacional.cuenta de forma
--               incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 02_ctl_funciones.sql (ctl.fn_row_hash)
-- Marca agua  : — (detección de cambios por dwh_row_hash, sin marca de agua)
-- Esperado    : 300 filas en la carga inicial; 0 en la segunda corrida
-- Nota        : La fuente no tiene fecha de modificación: se calcula SHA-256 de la
--               fila y solo se agrega una versión nueva si la clave (id_cuenta) no
--               existe en Bronze o si el hash cambió respecto a su última versión.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_bfn_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
BEGIN
    INSERT INTO bronze.bfn_cuenta (id_cuenta, numero_cuenta, id_cliente, codigo_sucursal, id_moneda, tipo_cuenta, fecha_apertura, estado, dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        -- 1) Fuente con hash de fila
        SELECT x.*,
               ctl.fn_row_hash(
                   x.id_cuenta::text,
                   x.numero_cuenta::text,
                   x.id_cliente::text,
                   x.codigo_sucursal::text,
                   x.id_moneda::text,
                   x.tipo_cuenta::text,
                   x.fecha_apertura::text,
                   x.estado::text) AS dwh_row_hash
        FROM  (SELECT o.id_cuenta,
               o.numero_cuenta::varchar(30) AS numero_cuenta,
               o.id_cliente,
               o.codigo_sucursal::varchar(10) AS codigo_sucursal,
               o.id_moneda,
               o.tipo_cuenta::varchar(20) AS tipo_cuenta,
               o.fecha_apertura,
               o.estado::varchar(5) AS estado
               FROM   operacional.cuenta AS o) AS x
    ),
    ultima AS (
        -- 2) Última versión guardada de cada clave
        SELECT DISTINCT ON (id_cuenta) id_cuenta, dwh_row_hash
        FROM   bronze.bfn_cuenta
        ORDER  BY id_cuenta, dwh_bronze_id DESC
    )
    -- 3) Delta: clave nueva o hash distinto (append-only)
    SELECT d.id_cuenta, d.numero_cuenta, d.id_cliente, d.codigo_sucursal, d.id_moneda, d.tipo_cuenta, d.fecha_apertura, d.estado, d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u ON u.id_cuenta IS NOT DISTINCT FROM d.id_cuenta
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY d.id_cuenta;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_bfn_cuenta();    -- 1ª vez: 300 filas
   CALL bronze.load_bfn_cuenta();    -- 2ª vez: 0 filas nuevas
   SELECT count(*) AS filas FROM bronze.bfn_cuenta;
*/
