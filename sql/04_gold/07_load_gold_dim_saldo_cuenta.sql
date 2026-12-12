-- =============================================================================
-- sql/04_gold/07_load_gold_dim_saldo_cuenta.sql
-- Objetivo    : Cargar gold.dim_saldo_cuenta desde silver.bfn_saldo_inicial_cuenta,
--               resolviendo las claves subrogadas de cuenta y moneda.
-- Depende de  : 00_ddl_gold.sql; silver.load_bfn_saldo_inicial_cuenta;
--               gold.dim_cuenta y gold.dim_moneda ya cargadas
-- Marca agua  : gold.dim_saldo_cuenta = último dwh_batch_id de
--               silver.bfn_saldo_inicial_cuenta procesado
-- Esperado    : 296 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Si a algún saldo le falta una dimensión se detiene con error y la
--               marca de agua NO avanza: así nunca se pierden filas en silencio.
--               Upsert por la clave natural id_saldo_inicial.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_saldo_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
    v_falta    text;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.dim_saldo_cuenta' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.dim_saldo_cuenta en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta
    FROM   silver.bfn_saldo_inicial_cuenta WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    -- Todo saldo del lote debe tener su cuenta y su moneda
    SELECT concat_ws(', ',
               CASE WHEN dc.cuenta_key IS NULL THEN 'cuenta ' || s.id_cuenta  END,
               CASE WHEN dm.moneda_key IS NULL THEN 'moneda ' || s.id_moneda  END)
           || ' (saldo inicial ' || s.id_saldo_inicial || ')'
    INTO   v_falta
    FROM   silver.bfn_saldo_inicial_cuenta AS s
    LEFT JOIN gold.dim_cuenta AS dc ON dc.id_cuenta = s.id_cuenta
    LEFT JOIN gold.dim_moneda AS dm ON dm.id_moneda = s.id_moneda
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
      AND  (dc.cuenta_key IS NULL OR dm.moneda_key IS NULL)
    ORDER  BY s.id_saldo_inicial
    LIMIT  1;
    IF v_falta IS NOT NULL THEN
        RAISE EXCEPTION 'gold.load_dim_saldo_cuenta: falta la dimensión de %. Cargar antes dim_cuenta y dim_moneda.',
                        v_falta;
    END IF;

    INSERT INTO gold.dim_saldo_cuenta AS t
           (id_saldo_inicial, cuenta_key, moneda_key, fecha_saldo_inicial, saldo_inicial, dwh_batch_id)
    SELECT s.id_saldo_inicial, dc.cuenta_key, dm.moneda_key,
           s.fecha_saldo_inicial, s.saldo_inicial, v_batch_id
    FROM   silver.bfn_saldo_inicial_cuenta AS s
    JOIN   gold.dim_cuenta AS dc ON dc.id_cuenta = s.id_cuenta
    JOIN   gold.dim_moneda AS dm ON dm.id_moneda = s.id_moneda
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (id_saldo_inicial) DO UPDATE
       SET cuenta_key = excluded.cuenta_key, moneda_key = excluded.moneda_key,
           fecha_saldo_inicial = excluded.fecha_saldo_inicial, saldo_inicial = excluded.saldo_inicial,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.cuenta_key, t.moneda_key, t.fecha_saldo_inicial, t.saldo_inicial)
           IS DISTINCT FROM
           (excluded.cuenta_key, excluded.moneda_key, excluded.fecha_saldo_inicial, excluded.saldo_inicial);

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.dim_saldo_cuenta';
END;
$$;

/* Prueba rápida (antes: silver.load_bfn_saldo_inicial_cuenta(), gold.load_dim_cuenta() y gold.load_dim_moneda()):
   CALL gold.load_dim_saldo_cuenta();   -- 1ª vez: 296 filas
   CALL gold.load_dim_saldo_cuenta();   -- 2ª vez: sin cambios
   SELECT count(*) FROM gold.dim_saldo_cuenta;
*/
