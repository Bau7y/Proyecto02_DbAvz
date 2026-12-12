-- =============================================================================
-- sql/04_gold/02_load_gold_dim_moneda.sql
-- Objetivo    : Cargar gold.dim_moneda desde silver.bfn_moneda.
-- Depende de  : 00_ddl_gold.sql; silver.load_bfn_moneda; 03_ctl_semilla.sql
-- Marca agua  : gold.dim_moneda = último dwh_batch_id de silver.bfn_moneda procesado
-- Esperado    : 4 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Upsert por la clave natural id_moneda; moneda_key se conserva.
--               dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_moneda()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.dim_moneda' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.dim_moneda en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta FROM silver.bfn_moneda WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    INSERT INTO gold.dim_moneda AS t (id_moneda, codigo_iso, nombre, es_base, dwh_batch_id)
    SELECT s.id_moneda, s.codigo_iso, s.nombre, s.es_base, v_batch_id
    FROM   silver.bfn_moneda AS s
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (id_moneda) DO UPDATE
       SET codigo_iso = excluded.codigo_iso, nombre = excluded.nombre, es_base = excluded.es_base,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.codigo_iso, t.nombre, t.es_base)
           IS DISTINCT FROM (excluded.codigo_iso, excluded.nombre, excluded.es_base);

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.dim_moneda';
END;
$$;

/* Prueba rápida (antes: CALL silver.load_bfn_moneda();):
   CALL gold.load_dim_moneda();   -- 1ª vez: 4 filas
   CALL gold.load_dim_moneda();   -- 2ª vez: sin cambios
   SELECT * FROM gold.dim_moneda ORDER BY moneda_key;
*/
