-- =============================================================================
-- sql/04_gold/03_load_gold_dim_sucursal.sql
-- Objetivo    : Cargar gold.dim_sucursal desde silver.xlsx_sucursales.
-- Depende de  : 00_ddl_gold.sql; silver.load_xlsx_sucursales; 03_ctl_semilla.sql
-- Marca agua  : gold.dim_sucursal = último dwh_batch_id de silver.xlsx_sucursales procesado
-- Esperado    : 10 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Upsert por la clave natural codigo_sucursal; sucursal_key se conserva.
--               dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_sucursal()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.dim_sucursal' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.dim_sucursal en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta FROM silver.xlsx_sucursales WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    INSERT INTO gold.dim_sucursal AS t
           (codigo_sucursal, id_sucursal, nombre, provincia, canton, estado, dwh_batch_id)
    SELECT s.codigo_sucursal, s.id_sucursal, s.nombre, s.provincia, s.canton, s.estado, v_batch_id
    FROM   silver.xlsx_sucursales AS s
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (codigo_sucursal) DO UPDATE
       SET id_sucursal = excluded.id_sucursal, nombre = excluded.nombre,
           provincia = excluded.provincia, canton = excluded.canton, estado = excluded.estado,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.id_sucursal, t.nombre, t.provincia, t.canton, t.estado)
           IS DISTINCT FROM
           (excluded.id_sucursal, excluded.nombre, excluded.provincia, excluded.canton, excluded.estado);

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.dim_sucursal';
END;
$$;

/* Prueba rápida (antes: CALL silver.load_xlsx_sucursales();):
   CALL gold.load_dim_sucursal();   -- 1ª vez: 10 filas
   CALL gold.load_dim_sucursal();   -- 2ª vez: sin cambios
   SELECT * FROM gold.dim_sucursal ORDER BY sucursal_key;
*/
