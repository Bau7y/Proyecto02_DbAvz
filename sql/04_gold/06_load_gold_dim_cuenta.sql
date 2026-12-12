-- =============================================================================
-- sql/04_gold/06_load_gold_dim_cuenta.sql
-- Objetivo    : Cargar gold.dim_cuenta desde silver.bfn_cuenta, resolviendo las
--               claves subrogadas de cliente, sucursal y moneda.
-- Depende de  : 00_ddl_gold.sql; silver.load_bfn_cuenta; gold.dim_cliente,
--               gold.dim_sucursal y gold.dim_moneda ya cargadas
-- Marca agua  : gold.dim_cuenta = último dwh_batch_id de silver.bfn_cuenta procesado
-- Esperado    : 296 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Si a alguna cuenta le falta una dimensión se detiene con error y la
--               marca de agua NO avanza: así nunca se pierden filas en silencio.
--               Upsert por la clave natural id_cuenta; cuenta_key se conserva.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
    v_falta    text;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.dim_cuenta' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.dim_cuenta en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta FROM silver.bfn_cuenta WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    -- Toda cuenta del lote debe tener sus tres dimensiones
    SELECT concat_ws(', ',
               CASE WHEN dc.cliente_key  IS NULL THEN 'cliente '  || s.id_cliente       END,
               CASE WHEN ds.sucursal_key IS NULL THEN 'sucursal ' || s.codigo_sucursal  END,
               CASE WHEN dm.moneda_key   IS NULL THEN 'moneda '   || s.id_moneda        END)
           || ' (cuenta ' || s.id_cuenta || ')'
    INTO   v_falta
    FROM   silver.bfn_cuenta AS s
    LEFT JOIN gold.dim_cliente  AS dc ON dc.id_cliente = s.id_cliente
    LEFT JOIN gold.dim_sucursal AS ds ON ds.codigo_sucursal = s.codigo_sucursal
    LEFT JOIN gold.dim_moneda   AS dm ON dm.id_moneda = s.id_moneda
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
      AND  (dc.cliente_key IS NULL OR ds.sucursal_key IS NULL OR dm.moneda_key IS NULL)
    ORDER  BY s.id_cuenta
    LIMIT  1;
    IF v_falta IS NOT NULL THEN
        RAISE EXCEPTION 'gold.load_dim_cuenta: falta la dimensión de %. Cargar antes dim_cliente, dim_sucursal y dim_moneda.',
                        v_falta;
    END IF;

    INSERT INTO gold.dim_cuenta AS t
           (id_cuenta, numero_cuenta, cliente_key, sucursal_key, moneda_key,
            tipo_cuenta, fecha_apertura, estado, dwh_batch_id)
    SELECT s.id_cuenta, s.numero_cuenta, dc.cliente_key, ds.sucursal_key, dm.moneda_key,
           s.tipo_cuenta, s.fecha_apertura, s.estado, v_batch_id
    FROM   silver.bfn_cuenta AS s
    JOIN   gold.dim_cliente  AS dc ON dc.id_cliente = s.id_cliente
    JOIN   gold.dim_sucursal AS ds ON ds.codigo_sucursal = s.codigo_sucursal
    JOIN   gold.dim_moneda   AS dm ON dm.id_moneda = s.id_moneda
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (id_cuenta) DO UPDATE
       SET numero_cuenta = excluded.numero_cuenta, cliente_key = excluded.cliente_key,
           sucursal_key = excluded.sucursal_key, moneda_key = excluded.moneda_key,
           tipo_cuenta = excluded.tipo_cuenta, fecha_apertura = excluded.fecha_apertura,
           estado = excluded.estado,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.numero_cuenta, t.cliente_key, t.sucursal_key, t.moneda_key,
            t.tipo_cuenta, t.fecha_apertura, t.estado)
           IS DISTINCT FROM
           (excluded.numero_cuenta, excluded.cliente_key, excluded.sucursal_key, excluded.moneda_key,
            excluded.tipo_cuenta, excluded.fecha_apertura, excluded.estado);

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.dim_cuenta';
END;
$$;

/* Prueba rápida (antes: silver.load_bfn_cuenta() y las dimensiones de cliente, sucursal y moneda):
   CALL gold.load_dim_cuenta();   -- 1ª vez: 296 filas
   CALL gold.load_dim_cuenta();   -- 2ª vez: sin cambios
   SELECT count(*) FROM gold.dim_cuenta;
*/
