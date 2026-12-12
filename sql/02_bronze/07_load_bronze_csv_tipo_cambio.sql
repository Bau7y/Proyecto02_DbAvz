-- =============================================================================
-- sql/02_bronze/07_load_bronze_csv_tipo_cambio.sql
-- Objetivo    : Cargar bronze.csv_tipo_cambio desde fuentes/02_TipoCambio.csv de
--               forma incremental por hash.
-- Depende de  : 00_ddl_bronze.sql; 03_ctl_semilla.sql (ctl.parametro ruta_fuentes)
-- Marca agua  : — (hash por la clave fecha_tipo_cambio + codigo_moneda)
-- Esperado    : 730 filas en la carga inicial (USD y EUR, 365 cada una); 0 en la
--               segunda corrida
-- Nota        : COPY del archivo a una tabla temporal (todo texto) y luego se
--               agregan solo claves nuevas o versiones cambiadas.
--               CSV: separador ';', UTF-8 con BOM, encabezado en la fila 1 (el BOM
--               queda en el encabezado, que se salta).
--               COPY lee el archivo desde el servidor de PostgreSQL: el usuario
--               debe ser superusuario o tener el rol pg_read_server_files, y el
--               servicio debe poder leer la carpeta de ruta_fuentes.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_csv_tipo_cambio()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_nombre   text   := '02_TipoCambio.csv';
    v_ruta     text;
BEGIN
    SELECT valor INTO v_ruta FROM ctl.parametro WHERE nombre = 'ruta_fuentes';
    IF v_ruta IS NULL THEN
        RAISE EXCEPTION 'Falta el parámetro ruta_fuentes en ctl.parametro (ejecutar 03_ctl_semilla.sql).';
    END IF;

    -- 1) Archivo -> tabla temporal (todo texto)
    IF to_regclass('pg_temp.tmp_landing_tipo_cambio') IS NOT NULL THEN
        DROP TABLE tmp_landing_tipo_cambio;   -- por si se llama dos veces en la misma transacción
    END IF;
    CREATE TEMP TABLE tmp_landing_tipo_cambio (
        fecha_tipo_cambio text, codigo_moneda text, tipo_cambio_crc text,
        fuente text, referencia text
    ) ON COMMIT DROP;

    EXECUTE format(
        'COPY tmp_landing_tipo_cambio FROM %L WITH (FORMAT csv, HEADER true, DELIMITER %L, ENCODING %L)',
        rtrim(v_ruta, '/\') || '/' || v_nombre, ';', 'UTF8');

    -- 2) Origen con hash (se quita un CR sobrante y las filas totalmente vacías)
    -- 3) Delta: clave nueva o hash distinto (append-only)
    INSERT INTO bronze.csv_tipo_cambio
           (fecha_tipo_cambio, codigo_moneda, tipo_cambio_crc, fuente, referencia, archivo_origen,
            dwh_row_hash, dwh_batch_id)
    WITH origen AS (
        SELECT x.*,
               ctl.fn_row_hash(x.fecha_tipo_cambio, x.codigo_moneda, x.tipo_cambio_crc,
                               x.fuente, x.referencia, x.archivo_origen) AS dwh_row_hash
        FROM  (SELECT l.fecha_tipo_cambio::varchar(30)               AS fecha_tipo_cambio,
                      l.codigo_moneda::varchar(10)                   AS codigo_moneda,
                      l.tipo_cambio_crc::varchar(30)                 AS tipo_cambio_crc,
                      l.fuente::varchar(100)                         AS fuente,
                      replace(l.referencia, chr(13), '')::varchar(100) AS referencia,
                      v_nombre::varchar(260)                         AS archivo_origen
               FROM   tmp_landing_tipo_cambio AS l
               WHERE  length(concat(l.fecha_tipo_cambio, l.codigo_moneda, l.tipo_cambio_crc,
                                    l.fuente, replace(l.referencia, chr(13), ''))) > 0) AS x
    ),
    ultima AS (
        SELECT DISTINCT ON (fecha_tipo_cambio, codigo_moneda)
               fecha_tipo_cambio, codigo_moneda, dwh_row_hash
        FROM   bronze.csv_tipo_cambio
        ORDER  BY fecha_tipo_cambio, codigo_moneda, dwh_bronze_id DESC
    )
    SELECT d.fecha_tipo_cambio, d.codigo_moneda, d.tipo_cambio_crc, d.fuente, d.referencia, d.archivo_origen,
           d.dwh_row_hash, v_batch_id
    FROM   origen AS d
    LEFT   JOIN ultima AS u
           ON  u.fecha_tipo_cambio IS NOT DISTINCT FROM d.fecha_tipo_cambio
           AND u.codigo_moneda     IS NOT DISTINCT FROM d.codigo_moneda
    WHERE  u.dwh_row_hash IS NULL OR u.dwh_row_hash <> d.dwh_row_hash
    ORDER  BY d.fecha_tipo_cambio, d.codigo_moneda;
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_csv_tipo_cambio();   -- 1ª vez: 730 filas
   CALL bronze.load_csv_tipo_cambio();   -- 2ª vez: 0 filas
   SELECT codigo_moneda, count(*) AS filas, min(fecha_tipo_cambio) AS desde, max(fecha_tipo_cambio) AS hasta
   FROM bronze.csv_tipo_cambio GROUP BY codigo_moneda;   -- EUR y USD: 365, 2025-01-02 a 2026-01-01
   -- Prueba incremental: agregar una fila al final del CSV y volver a llamar -> entra solo esa fila.
*/
