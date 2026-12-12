-- =============================================================================
-- sql/02_bronze/05_load_bronze_bfn_saldo_inicial_cuenta.sql
-- Objetivo    : Cargar bronze.bfn_saldo_inicial_cuenta desde operacional.saldo_inicial_cuenta de forma
--               incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 02_ctl_funciones.sql (ctl.fn_row_hash)
-- Marca agua  : — (detección de cambios por dwh_row_hash, sin marca de agua)
-- Esperado    : 300 filas en la carga inicial; 0 en la segunda corrida
-- Nota        : La fuente no tiene fecha de modificación: se calcula SHA-256 de la
--               fila y solo se agrega una versión nueva si la clave (id_saldo_inicial) no
--               existe en Bronze o si el hash cambió respecto a su última versión.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_bfn_saldo_inicial_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
BEGIN
    INSERT INTO bronze.bfn_saldo_inicial_cuenta (id_saldo_inicial, id_cuenta, fecha_saldo_inicial, saldo_inicial, id_moneda, dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        -- 1) Fuente con hash de fila
        SELECT x.*,
               ctl.fn_row_hash(
                   x.id_saldo_inicial::text,
                   x.id_cuenta::text,
                   x.fecha_saldo_inicial::text,
                   x.saldo_inicial::text,
                   x.id_moneda::text) AS dwh_row_hash
        FROM  (SELECT o.id_saldo_inicial,
               o.id_cuenta,
               o.fecha_saldo_inicial,
               o.saldo_inicial,
               o.id_moneda
               FROM   operacional.saldo_inicial_cuenta AS o) AS x
    ),
    ultima AS (
        -- 2) Última versión guardada de cada clave
        SELECT DISTINCT ON (id_saldo_inicial) id_saldo_inicial, dwh_row_hash
        FROM   bronze.bfn_saldo_inicial_cuenta
        ORDER  BY id_saldo_inicial, dwh_bronze_id DESC
    )
    -- 3) Delta: clave nueva o hash distinto (append-only)
    SELECT d.id_saldo_inicial, d.id_cuenta, d.fecha_saldo_inicial, d.saldo_inicial, d.id_moneda, d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u ON u.id_saldo_inicial IS NOT DISTINCT FROM d.id_saldo_inicial
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY d.id_saldo_inicial;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_bfn_saldo_inicial_cuenta();    -- 1ª vez: 300 filas
   CALL bronze.load_bfn_saldo_inicial_cuenta();    -- 2ª vez: 0 filas nuevas
   SELECT count(*) AS filas FROM bronze.bfn_saldo_inicial_cuenta;
*/
