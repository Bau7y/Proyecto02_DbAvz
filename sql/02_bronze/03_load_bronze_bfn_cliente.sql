-- =============================================================================
-- sql/02_bronze/03_load_bronze_bfn_cliente.sql
-- Objetivo    : Cargar bronze.bfn_cliente desde operacional.cliente de forma
--               incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 02_ctl_funciones.sql (ctl.fn_row_hash)
-- Marca agua  : — (detección de cambios por dwh_row_hash, sin marca de agua)
-- Esperado    : 200 filas en la carga inicial; 0 en la segunda corrida
-- Nota        : La fuente no tiene fecha de modificación: se calcula SHA-256 de la
--               fila y solo se agrega una versión nueva si la clave (id_cliente) no
--               existe en Bronze o si el hash cambió respecto a su última versión.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_bfn_cliente()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
BEGIN
    INSERT INTO bronze.bfn_cliente (id_cliente, identificacion, nombre, apellido, correo, telefono, fecha_nacimiento, fecha_registro, estado, dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        -- 1) Fuente con hash de fila
        SELECT x.*,
               ctl.fn_row_hash(
                   x.id_cliente::text,
                   x.identificacion::text,
                   x.nombre::text,
                   x.apellido::text,
                   x.correo::text,
                   x.telefono::text,
                   x.fecha_nacimiento::text,
                   x.fecha_registro::text,
                   x.estado::text) AS dwh_row_hash
        FROM  (SELECT o.id_cliente,
               o.identificacion::varchar(30) AS identificacion,
               o.nombre::varchar(100) AS nombre,
               o.apellido::varchar(100) AS apellido,
               o.correo::varchar(150) AS correo,
               o.telefono::varchar(30) AS telefono,
               o.fecha_nacimiento,
               o.fecha_registro,
               o.estado::varchar(5) AS estado
               FROM   operacional.cliente AS o) AS x
    ),
    ultima AS (
        -- 2) Última versión guardada de cada clave
        SELECT DISTINCT ON (id_cliente) id_cliente, dwh_row_hash
        FROM   bronze.bfn_cliente
        ORDER  BY id_cliente, dwh_bronze_id DESC
    )
    -- 3) Delta: clave nueva o hash distinto (append-only)
    SELECT d.id_cliente, d.identificacion, d.nombre, d.apellido, d.correo, d.telefono, d.fecha_nacimiento, d.fecha_registro, d.estado, d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u ON u.id_cliente IS NOT DISTINCT FROM d.id_cliente
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY d.id_cliente;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_bfn_cliente();    -- 1ª vez: 200 filas
   CALL bronze.load_bfn_cliente();    -- 2ª vez: 0 filas nuevas
   SELECT count(*) AS filas FROM bronze.bfn_cliente;
*/
