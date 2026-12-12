-- =============================================================================
-- sql/04_gold/08_load_gold_fact_tipo_cambio.sql
-- Objetivo    : Cargar gold.fact_tipo_cambio desde silver.csv_tipo_cambio,
--               resolviendo las claves de fecha y moneda.
-- Depende de  : 00_ddl_gold.sql; silver.load_csv_tipo_cambio; gold.dim_fecha y
--               gold.dim_moneda ya cargadas
-- Marca agua  : gold.fact_tipo_cambio = último dwh_batch_id de
--               silver.csv_tipo_cambio procesado
-- Esperado    : 1 188 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Si a alguna tasa le falta su fecha en dim_fecha o su moneda en
--               dim_moneda se detiene con error y la marca de agua NO avanza.
--               Upsert por (fecha_key, moneda_key) solo cuando cambia la tasa.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_fact_tipo_cambio()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
    v_falta    text;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.fact_tipo_cambio' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.fact_tipo_cambio en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta
    FROM   silver.csv_tipo_cambio WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    -- Toda tasa del lote debe tener su fecha en dim_fecha y su moneda en dim_moneda
    SELECT concat_ws(', ',
               CASE WHEN df.fecha_key  IS NULL THEN 'fecha '  || s.fecha_tipo_cambio END,
               CASE WHEN dm.moneda_key IS NULL THEN 'moneda ' || s.codigo_moneda     END)
           || ' (tipo de cambio ' || s.codigo_moneda || ' ' || s.fecha_tipo_cambio || ')'
    INTO   v_falta
    FROM   silver.csv_tipo_cambio AS s
    LEFT JOIN gold.dim_fecha  AS df ON df.fecha_key = to_char(s.fecha_tipo_cambio, 'YYYYMMDD')::integer
    LEFT JOIN gold.dim_moneda AS dm ON dm.codigo_iso = s.codigo_moneda
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
      AND  (df.fecha_key IS NULL OR dm.moneda_key IS NULL)
    ORDER  BY s.fecha_tipo_cambio, s.codigo_moneda
    LIMIT  1;
    IF v_falta IS NOT NULL THEN
        RAISE EXCEPTION 'gold.load_fact_tipo_cambio: falta la dimensión de %. Cargar antes dim_fecha y dim_moneda.',
                        v_falta;
    END IF;

    INSERT INTO gold.fact_tipo_cambio AS t
           (fecha_key, moneda_key, tipo_cambio_crc, dwh_batch_id)
    SELECT df.fecha_key, dm.moneda_key, s.tipo_cambio_crc, v_batch_id
    FROM   silver.csv_tipo_cambio AS s
    JOIN   gold.dim_fecha  AS df ON df.fecha_key = to_char(s.fecha_tipo_cambio, 'YYYYMMDD')::integer
    JOIN   gold.dim_moneda AS dm ON dm.codigo_iso = s.codigo_moneda
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (fecha_key, moneda_key) DO UPDATE
       SET tipo_cambio_crc = excluded.tipo_cambio_crc,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE t.tipo_cambio_crc IS DISTINCT FROM excluded.tipo_cambio_crc;

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.fact_tipo_cambio';
END;
$$;

/* Prueba rápida (antes: silver.load_csv_tipo_cambio(), gold.load_dim_fecha() y gold.load_dim_moneda()):
   CALL gold.load_fact_tipo_cambio();   -- 1ª vez: 1 188 filas
   CALL gold.load_fact_tipo_cambio();   -- 2ª vez: sin cambios
   SELECT count(*), min(fecha_key), max(fecha_key) FROM gold.fact_tipo_cambio;
*/
