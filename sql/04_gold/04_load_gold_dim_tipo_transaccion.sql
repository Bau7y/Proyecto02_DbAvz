-- =============================================================================
-- sql/04_gold/04_load_gold_dim_tipo_transaccion.sql
-- Objetivo    : Cargar gold.dim_tipo_transaccion desde silver.bfn_tipo_transaccion.
-- Depende de  : 00_ddl_gold.sql; silver.load_bfn_tipo_transaccion; 03_ctl_semilla.sql
-- Marca agua  : gold.dim_tipo_transaccion = último dwh_batch_id de
--               silver.bfn_tipo_transaccion procesado
-- Esperado    : 5 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Upsert por la clave natural id_tipo_transaccion; tipo_transaccion_key
--               se conserva. dwh_batch_id cambia únicamente en filas insertadas o
--               modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_tipo_transaccion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.dim_tipo_transaccion' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.dim_tipo_transaccion en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta FROM silver.bfn_tipo_transaccion WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    INSERT INTO gold.dim_tipo_transaccion AS t
           (id_tipo_transaccion, codigo, nombre, requiere_destino,
            naturaleza_origen, naturaleza_destino, dwh_batch_id)
    SELECT s.id_tipo_transaccion, s.codigo, s.nombre, s.requiere_destino,
           s.naturaleza_origen, s.naturaleza_destino, v_batch_id
    FROM   silver.bfn_tipo_transaccion AS s
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (id_tipo_transaccion) DO UPDATE
       SET codigo = excluded.codigo, nombre = excluded.nombre,
           requiere_destino = excluded.requiere_destino,
           naturaleza_origen = excluded.naturaleza_origen,
           naturaleza_destino = excluded.naturaleza_destino,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.codigo, t.nombre, t.requiere_destino, t.naturaleza_origen, t.naturaleza_destino)
           IS DISTINCT FROM
           (excluded.codigo, excluded.nombre, excluded.requiere_destino,
            excluded.naturaleza_origen, excluded.naturaleza_destino);

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.dim_tipo_transaccion';
END;
$$;

/* Prueba rápida (antes: CALL silver.load_bfn_tipo_transaccion();):
   CALL gold.load_dim_tipo_transaccion();   -- 1ª vez: 5 filas
   CALL gold.load_dim_tipo_transaccion();   -- 2ª vez: sin cambios
   SELECT * FROM gold.dim_tipo_transaccion ORDER BY tipo_transaccion_key;
*/
