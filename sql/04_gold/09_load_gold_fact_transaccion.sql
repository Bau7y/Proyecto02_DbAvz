-- =============================================================================
-- sql/04_gold/09_load_gold_fact_transaccion.sql
-- Objetivo    : Cargar gold.fact_transaccion desde silver.bfn_transaccion,
--               generando el movimiento ORIGEN y, si el tipo requiere destino,
--               también el movimiento DESTINO.
-- Depende de  : 00_ddl_gold.sql; silver.load_bfn_transaccion; todas las
--               dimensiones y gold.fact_tipo_cambio ya cargadas
-- Marca agua  : gold.fact_transaccion = último dwh_silver_id de
--               silver.bfn_transaccion procesado
-- Esperado    : 5 918 filas en la primera corrida (4 922 ORIGEN + 996 DESTINO);
--               0 cambios en la segunda
-- Nota        : Si a alguna transacción le falta una dimensión, su cuenta
--               destino (cuando el tipo la exige) o el tipo de cambio del día,
--               se detiene con error y la marca de agua NO avanza.
--               Ordena por dwh_silver_id y orden (ORIGEN=1, DESTINO=2) para que
--               transaccion_key siga el orden de llegada.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_fact_transaccion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
    v_falta    text;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.fact_transaccion' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.fact_transaccion en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_silver_id) INTO v_hasta
    FROM   silver.bfn_transaccion WHERE dwh_silver_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    -- Toda transacción del lote debe resolver todas sus llaves y su tipo de cambio
    SELECT concat_ws(', ',
               CASE WHEN df.fecha_key            IS NULL THEN 'fecha '               || s.fecha_transaccion::date  END,
               CASE WHEN dt.tipo_transaccion_key IS NULL THEN 'tipo de transacción ' || s.id_tipo_transaccion        END,
               CASE WHEN co.cuenta_key           IS NULL THEN 'cuenta origen '       || s.id_cuenta_origen           END,
               CASE WHEN dt.requiere_destino AND cd.cuenta_key IS NULL
                                                         THEN 'cuenta destino '      || coalesce(s.id_cuenta_destino::text, 'NULL') END,
               CASE WHEN dt.requiere_destino AND dt.naturaleza_destino IS NULL
                                                         THEN 'naturaleza destino'                                   END,
               CASE WHEN ds.sucursal_key         IS NULL THEN 'sucursal '            || s.codigo_sucursal            END,
               CASE WHEN dm.moneda_key           IS NULL THEN 'moneda '              || s.id_moneda                  END,
               CASE WHEN tc.tipo_cambio_crc      IS NULL THEN 'tipo de cambio ('     || coalesce(dm.codigo_iso::text, s.id_moneda::text)
                                                              || ', ' || s.fecha_transaccion::date || ')'            END)
           || ' (transacción ' || s.id_transaccion || ')'
    INTO   v_falta
    FROM   silver.bfn_transaccion      AS s
    LEFT JOIN gold.dim_fecha            AS df ON df.fecha = s.fecha_transaccion::date
    LEFT JOIN gold.dim_tipo_transaccion AS dt ON dt.id_tipo_transaccion = s.id_tipo_transaccion
    LEFT JOIN gold.dim_cuenta           AS co ON co.id_cuenta = s.id_cuenta_origen
    LEFT JOIN gold.dim_cuenta           AS cd ON cd.id_cuenta = s.id_cuenta_destino
    LEFT JOIN gold.dim_sucursal         AS ds ON ds.codigo_sucursal = s.codigo_sucursal
    LEFT JOIN gold.dim_moneda           AS dm ON dm.id_moneda = s.id_moneda
    LEFT JOIN gold.fact_tipo_cambio     AS tc ON tc.fecha_key = df.fecha_key AND tc.moneda_key = dm.moneda_key
    WHERE  s.dwh_silver_id > v_desde AND s.dwh_silver_id <= v_hasta
      AND  (df.fecha_key IS NULL
            OR dt.tipo_transaccion_key IS NULL
            OR co.cuenta_key IS NULL
            OR (dt.requiere_destino AND (cd.cuenta_key IS NULL OR dt.naturaleza_destino IS NULL))
            OR ds.sucursal_key IS NULL
            OR dm.moneda_key IS NULL
            OR tc.tipo_cambio_crc IS NULL)
    ORDER  BY s.dwh_silver_id
    LIMIT  1;
    IF v_falta IS NOT NULL THEN
        RAISE EXCEPTION 'gold.load_fact_transaccion: falta %. Cargar antes las dimensiones y fact_tipo_cambio.',
                        v_falta;
    END IF;

    INSERT INTO gold.fact_transaccion
           (id_transaccion, tipo_movimiento, fecha_key, cuenta_key, cliente_key,
            sucursal_key, moneda_key, tipo_transaccion_key, naturaleza,
            monto_original, tipo_cambio, monto_crc, monto_con_signo,
            numero_referencia, estado, dwh_batch_id)
    WITH base AS (
        SELECT s.dwh_silver_id,
               s.id_transaccion,
               df.fecha_key,
               co.cuenta_key               AS cuenta_origen_key,
               co.cliente_key              AS cliente_origen_key,
               cd.cuenta_key               AS cuenta_destino_key,
               cd.cliente_key              AS cliente_destino_key,
               ds.sucursal_key,
               dm.moneda_key,
               dt.tipo_transaccion_key,
               dt.requiere_destino,
               dt.naturaleza_origen,
               dt.naturaleza_destino,
               s.monto                     AS monto_original,
               tc.tipo_cambio_crc          AS tipo_cambio,
               round(s.monto * tc.tipo_cambio_crc, 2) AS monto_crc,
               s.numero_referencia,
               s.estado
        FROM   silver.bfn_transaccion      AS s
        JOIN   gold.dim_fecha              AS df ON df.fecha = s.fecha_transaccion::date
        JOIN   gold.dim_tipo_transaccion   AS dt ON dt.id_tipo_transaccion = s.id_tipo_transaccion
        JOIN   gold.dim_cuenta             AS co ON co.id_cuenta = s.id_cuenta_origen
        LEFT   JOIN gold.dim_cuenta        AS cd ON cd.id_cuenta = s.id_cuenta_destino
        JOIN   gold.dim_sucursal           AS ds ON ds.codigo_sucursal = s.codigo_sucursal
        JOIN   gold.dim_moneda             AS dm ON dm.id_moneda = s.id_moneda
        JOIN   gold.fact_tipo_cambio       AS tc ON tc.fecha_key = df.fecha_key AND tc.moneda_key = dm.moneda_key
        WHERE  s.dwh_silver_id > v_desde AND s.dwh_silver_id <= v_hasta
    ),
    movimientos AS (
        -- Movimiento ORIGEN (siempre)
        SELECT b.dwh_silver_id,
               1                           AS orden,
               b.id_transaccion,
               'ORIGEN'::varchar(7)        AS tipo_movimiento,
               b.fecha_key,
               b.cuenta_origen_key         AS cuenta_key,
               b.cliente_origen_key        AS cliente_key,
               b.sucursal_key,
               b.moneda_key,
               b.tipo_transaccion_key,
               b.naturaleza_origen         AS naturaleza,
               b.monto_original,
               b.tipo_cambio,
               b.monto_crc,
               CASE b.naturaleza_origen WHEN 'C' THEN b.monto_original ELSE -b.monto_original END AS monto_con_signo,
               b.numero_referencia,
               b.estado
        FROM   base AS b
        UNION ALL
        -- Movimiento DESTINO (solo cuando el tipo requiere destino)
        SELECT b.dwh_silver_id,
               2                           AS orden,
               b.id_transaccion,
               'DESTINO'::varchar(7)       AS tipo_movimiento,
               b.fecha_key,
               b.cuenta_destino_key        AS cuenta_key,
               b.cliente_destino_key       AS cliente_key,
               b.sucursal_key,
               b.moneda_key,
               b.tipo_transaccion_key,
               b.naturaleza_destino        AS naturaleza,
               b.monto_original,
               b.tipo_cambio,
               b.monto_crc,
               CASE b.naturaleza_destino WHEN 'C' THEN b.monto_original ELSE -b.monto_original END AS monto_con_signo,
               b.numero_referencia,
               b.estado
        FROM   base AS b
        WHERE  b.requiere_destino
    )
    SELECT m.id_transaccion, m.tipo_movimiento, m.fecha_key, m.cuenta_key, m.cliente_key,
           m.sucursal_key, m.moneda_key, m.tipo_transaccion_key, m.naturaleza,
           m.monto_original, m.tipo_cambio, m.monto_crc, m.monto_con_signo,
           m.numero_referencia, m.estado, v_batch_id
    FROM   movimientos AS m
    WHERE  NOT EXISTS (SELECT 1 FROM gold.fact_transaccion AS f
                       WHERE f.id_transaccion = m.id_transaccion
                         AND f.tipo_movimiento = m.tipo_movimiento)
    ORDER  BY m.dwh_silver_id, m.orden;

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.fact_transaccion';
END;
$$;

/* Prueba rápida (antes: silver.load_bfn_transaccion(), dimensiones y fact_tipo_cambio):
   CALL gold.load_fact_transaccion();   -- 1ª vez: 5 918 filas (4 922 ORIGEN + 996 DESTINO)
   CALL gold.load_fact_transaccion();   -- 2ª vez: sin cambios
   SELECT tipo_movimiento, count(*) FROM gold.fact_transaccion GROUP BY tipo_movimiento ORDER BY tipo_movimiento;
*/
