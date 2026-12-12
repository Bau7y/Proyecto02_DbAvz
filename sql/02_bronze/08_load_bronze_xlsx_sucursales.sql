-- =============================================================================
-- sql/02_bronze/08_load_bronze_xlsx_sucursales.sql
-- Objetivo    : Cargar bronze.xlsx_sucursales desde el catálogo de sucursales de
--               forma incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 03_ctl_semilla.sql (ctl.parametro ruta_fuentes)
-- Marca agua  : — (hash por codigo_sucursal)
-- Esperado    : 10 filas en la carga inicial; 0 en la segunda corrida
-- Nota        : PostgreSQL no lee .xlsx. La hoja "Sucursales" de
--               fuentes/03_Sucursales.xlsx se exportó tal cual a
--               fuentes/03_Sucursales.csv (separador ';', UTF-8) y este
--               procedimiento lee ese CSV con COPY. Si el Excel cambia, se vuelve
--               a exportar la hoja a CSV con el mismo nombre y formato.
--               archivo_origen guarda el nombre del Excel para la trazabilidad.
--               Mismos permisos de COPY que 07_load_bronze_csv_tipo_cambio.sql.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_xlsx_sucursales()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_archivo  text   := '03_Sucursales.csv';
    v_origen   text   := '03_Sucursales.xlsx';
    v_ruta     text;
BEGIN
    SELECT valor INTO v_ruta FROM ctl.parametro WHERE nombre = 'ruta_fuentes';
    IF v_ruta IS NULL THEN
        RAISE EXCEPTION 'Falta el parámetro ruta_fuentes en ctl.parametro (ejecutar 03_ctl_semilla.sql).';
    END IF;

    -- 1) Archivo -> tabla temporal (todo texto)
    IF to_regclass('pg_temp.tmp_landing_sucursales') IS NOT NULL THEN
        DROP TABLE tmp_landing_sucursales;   -- por si se llama dos veces en la misma transacción
    END IF;
    CREATE TEMP TABLE tmp_landing_sucursales (
        id_sucursal text, codigo_sucursal text, nombre text,
        provincia text, canton text, estado text
    ) ON COMMIT DROP;

    EXECUTE format(
        'COPY tmp_landing_sucursales FROM %L WITH (FORMAT csv, HEADER true, DELIMITER %L, ENCODING %L)',
        rtrim(v_ruta, '/\') || '/' || v_archivo, ';', 'UTF8');

    -- 2) Origen con hash  3) Delta: clave nueva o hash distinto (append-only)
    INSERT INTO bronze.xlsx_sucursales
           (id_sucursal, codigo_sucursal, nombre, provincia, canton, estado, archivo_origen,
            dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        SELECT x.*,
               ctl.fn_row_hash(x.id_sucursal, x.codigo_sucursal, x.nombre,
                               x.provincia, x.canton, x.estado) AS dwh_row_hash
        FROM  (SELECT l.id_sucursal::varchar(30)     AS id_sucursal,
                      l.codigo_sucursal::varchar(10) AS codigo_sucursal,
                      l.nombre::varchar(100)         AS nombre,
                      l.provincia::varchar(50)       AS provincia,
                      l.canton::varchar(50)          AS canton,
                      replace(l.estado, chr(13), '')::varchar(5) AS estado,
                      v_origen::varchar(260)         AS archivo_origen
               FROM   tmp_landing_sucursales AS l
               WHERE  length(concat(l.id_sucursal, l.codigo_sucursal, l.nombre, l.provincia,
                                    l.canton, replace(l.estado, chr(13), ''))) > 0) AS x
    ),
    ultima AS (
        SELECT DISTINCT ON (codigo_sucursal) codigo_sucursal, dwh_row_hash
        FROM   bronze.xlsx_sucursales
        ORDER  BY codigo_sucursal, dwh_bronze_id DESC
    )
    SELECT d.id_sucursal, d.codigo_sucursal, d.nombre, d.provincia, d.canton, d.estado, d.archivo_origen,
           d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u ON u.codigo_sucursal IS NOT DISTINCT FROM d.codigo_sucursal
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY ctl.fn_try_int(d.id_sucursal), d.codigo_sucursal;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_xlsx_sucursales();   -- 1ª vez: 10 filas
   CALL bronze.load_xlsx_sucursales();   -- 2ª vez: 0 filas
   SELECT * FROM bronze.xlsx_sucursales ORDER BY dwh_bronze_id;
*/
