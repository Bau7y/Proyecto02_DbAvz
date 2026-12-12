-- =============================================================================
-- sql/03_silver/03_load_silver_xlsx_sucursales.sql
-- Objetivo    : Limpiar, tipar, validar y cargar silver.xlsx_sucursales.
-- Depende de  : 00_ddl_silver.sql; bronze.load_xlsx_sucursales; 03_ctl_semilla.sql
-- Reglas      : V01 codigo_sucursal repetido (upper/trim; queda la última versión)
--               V04 código o nombre vacíos
-- Marca agua  : silver.xlsx_sucursales = último dwh_bronze_id procesado
-- Esperado    : 10 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : id_sucursal llega como texto desde el archivo: se convierte con
--               ctl.fn_try_int (NULL si no es un entero).
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_xlsx_sucursales()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.xlsx_sucursales' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.xlsx_sucursales en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.xlsx_sucursales WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;
    END IF;

    INSERT INTO silver.xlsx_sucursales AS t
           (codigo_sucursal, id_sucursal, nombre, provincia, canton, estado, dwh_batch_id)
    WITH nuevo AS (
        -- 1) Filas nuevas de Bronze, limpias y tipadas; V01: la última versión por código
        SELECT DISTINCT ON (upper(btrim(b.codigo_sucursal)))
               b.dwh_bronze_id,
               upper(btrim(b.codigo_sucursal))         AS codigo_sucursal,
               ctl.fn_try_int(b.id_sucursal)           AS id_sucursal,
               btrim(b.nombre)                         AS nombre,
               nullif(btrim(b.provincia), '')          AS provincia,
               nullif(btrim(b.canton), '')             AS canton,
               upper(nullif(btrim(b.estado), ''))      AS estado
        FROM   bronze.xlsx_sucursales AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
        ORDER  BY upper(btrim(b.codigo_sucursal)), b.dwh_bronze_id DESC
    )
    -- 2) V04 código y nombre obligatorios
    SELECT n.codigo_sucursal, n.id_sucursal, n.nombre, n.provincia, n.canton, n.estado, v_batch_id
    FROM   nuevo AS n
    WHERE  length(coalesce(n.codigo_sucursal, '')) > 0
      AND  length(coalesce(n.nombre, '')) > 0
    -- 3) Upsert
    ON CONFLICT (codigo_sucursal) DO UPDATE
       SET id_sucursal = excluded.id_sucursal, nombre = excluded.nombre, provincia = excluded.provincia,
           canton = excluded.canton, estado = excluded.estado,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.id_sucursal, t.nombre, t.provincia, t.canton, t.estado)
           IS DISTINCT FROM
           (excluded.id_sucursal, excluded.nombre, excluded.provincia, excluded.canton, excluded.estado);

    -- 4) Marca de agua
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.xlsx_sucursales';
END;
$$;

/* Prueba rápida (antes: CALL bronze.load_xlsx_sucursales();):
   CALL silver.load_xlsx_sucursales();   -- 1ª vez: 10 filas
   CALL silver.load_xlsx_sucursales();   -- 2ª vez: sin cambios
   SELECT * FROM silver.xlsx_sucursales ORDER BY id_sucursal;
*/
