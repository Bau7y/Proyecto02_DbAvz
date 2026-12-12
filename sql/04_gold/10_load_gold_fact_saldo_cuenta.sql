-- =============================================================================
-- sql/04_gold/10_load_gold_fact_saldo_cuenta.sql
-- Objetivo    : Calcular y mantener gold.fact_saldo_cuenta de forma incremental,
--               recalculando únicamente desde el primer mes afectado de cada cuenta.
-- Depende de  : 00_ddl_gold.sql; gold.dim_fecha, gold.dim_saldo_cuenta,
--               gold.fact_tipo_cambio y gold.fact_transaccion ya cargadas
-- Marca agua  : gold.fact_saldo_cuenta = último transaccion_key de
--               gold.fact_transaccion procesado
-- Esperado    : 3 848 filas en la primera corrida (296 cuentas x 13 meses,
--               202501 ... 202601); 0 cambios en la segunda
-- Nota        : Considera solo movimientos aprobados (estado = 'A') expresados
--               en la moneda de la cuenta (si el movimiento viene en otra moneda,
--               convierte monto_crc usando la tasa del día de la cuenta).
--               Detecta cuentas afectadas por: movimientos nuevos, meses faltantes,
--               cambios en la tasa de cierre o cambios en el saldo inicial.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_fact_saldo_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
    v_falta    text;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.fact_saldo_cuenta' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.fact_saldo_cuenta en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT coalesce(max(transaccion_key), v_desde) INTO v_hasta
    FROM   gold.fact_transaccion;

    -- 1) Saldo de arranque de cada cuenta: fila más antigua en dim_saldo_cuenta
    IF to_regclass('pg_temp.tmp_saldo_cuenta_base') IS NOT NULL THEN
        DROP TABLE tmp_saldo_cuenta_base;
    END IF;
    CREATE TEMP TABLE tmp_saldo_cuenta_base ON COMMIT DROP AS
    SELECT DISTINCT ON (s.cuenta_key)
           s.cuenta_key,
           s.moneda_key,
           s.saldo_inicial,
           to_char(s.fecha_saldo_inicial, 'YYYYMM')::integer AS mes_inicial
    FROM   gold.dim_saldo_cuenta AS s
    ORDER  BY s.cuenta_key, s.fecha_saldo_inicial, s.id_saldo_inicial;

    -- 2) Cierres de mes: fines de mes de dim_fecha <= última fecha con tipo de cambio
    IF to_regclass('pg_temp.tmp_saldo_mes') IS NOT NULL THEN
        DROP TABLE tmp_saldo_mes;
    END IF;
    CREATE TEMP TABLE tmp_saldo_mes ON COMMIT DROP AS
    SELECT (df.anio * 100 + df.mes)::integer AS anio_mes,
           df.fecha_key                      AS fecha_key_cierre
    FROM   gold.dim_fecha AS df
    WHERE  extract(day FROM df.fecha + 1) = 1
      AND  df.fecha_key <= (SELECT max(fecha_key) FROM gold.fact_tipo_cambio);

    -- 3) Primer mes afectado por cuenta y saldo de apertura (saldo_final del mes anterior o saldo_inicial)
    IF to_regclass('pg_temp.tmp_saldo_afectada') IS NOT NULL THEN
        DROP TABLE tmp_saldo_afectada;
    END IF;
    CREATE TEMP TABLE tmp_saldo_afectada ON COMMIT DROP AS
    WITH afectados AS (
        -- (a) Meses con movimientos aprobados nuevos
        SELECT ft.cuenta_key, (ft.fecha_key / 100)::integer AS anio_mes
        FROM   gold.fact_transaccion   AS ft
        JOIN   tmp_saldo_cuenta_base   AS c ON c.cuenta_key = ft.cuenta_key
        WHERE  ft.transaccion_key > v_desde
          AND  ft.transaccion_key <= v_hasta
          AND  ft.estado = 'A'
          AND  (ft.fecha_key / 100) >= c.mes_inicial
        UNION ALL
        -- (b) Meses >= mes_inicial que aún no existen en fact_saldo_cuenta
        SELECT c.cuenta_key, m.anio_mes
        FROM   tmp_saldo_cuenta_base AS c
        JOIN   tmp_saldo_mes         AS m ON m.anio_mes >= c.mes_inicial
        WHERE  NOT EXISTS (SELECT 1 FROM gold.fact_saldo_cuenta AS f
                           WHERE f.cuenta_key = c.cuenta_key AND f.anio_mes = m.anio_mes)
        UNION ALL
        -- (c) Cierres ya calculados cuya tasa de cierre cambió en fact_tipo_cambio
        SELECT f.cuenta_key, f.anio_mes
        FROM   gold.fact_saldo_cuenta AS f
        JOIN   gold.fact_tipo_cambio  AS tc
               ON tc.fecha_key = f.fecha_key_cierre AND tc.moneda_key = f.moneda_key
        WHERE  tc.tipo_cambio_crc IS DISTINCT FROM f.tipo_cambio_cierre
        UNION ALL
        -- (d) Cuentas cuyo saldo inicial o moneda inicial cambió
        SELECT c.cuenta_key, c.mes_inicial AS anio_mes
        FROM   tmp_saldo_cuenta_base AS c
        JOIN   gold.fact_saldo_cuenta AS f
               ON f.cuenta_key = c.cuenta_key AND f.anio_mes = c.mes_inicial
        WHERE  f.saldo_inicial IS DISTINCT FROM c.saldo_inicial
           OR  f.moneda_key    IS DISTINCT FROM c.moneda_key
    ),
    primer_mes AS (
        SELECT cuenta_key, min(anio_mes) AS mes_desde
        FROM   afectados
        GROUP  BY cuenta_key
    )
    SELECT p.cuenta_key,
           greatest(p.mes_desde, c.mes_inicial)        AS mes_desde,
           c.moneda_key,
           c.mes_inicial,
           coalesce(prev.saldo_final, c.saldo_inicial) AS apertura
    FROM   primer_mes            AS p
    JOIN   tmp_saldo_cuenta_base AS c ON c.cuenta_key = p.cuenta_key
    LEFT   JOIN LATERAL (
               SELECT f.saldo_final
               FROM   gold.fact_saldo_cuenta AS f
               WHERE  f.cuenta_key = p.cuenta_key
                 AND  f.anio_mes   < greatest(p.mes_desde, c.mes_inicial)
               ORDER  BY f.anio_mes DESC
               LIMIT  1
           ) AS prev ON true;

    -- Si ninguna cuenta se vio afectada, solo avanza la marca si hubo movimientos nuevos (p. ej. estado <> 'A')
    IF NOT EXISTS (SELECT 1 FROM tmp_saldo_afectada) THEN
        IF v_hasta > v_desde THEN
            UPDATE ctl.control_carga
               SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
             WHERE proceso = 'gold.fact_saldo_cuenta';
        END IF;
        RETURN;
    END IF;

    -- 4) Validar que exista tipo de cambio de cierre para cada cuenta/mes a recalcular
    SELECT 'cierre ' || m.fecha_key_cierre || ' moneda_key ' || a.moneda_key
           || ' (cuenta_key ' || a.cuenta_key || ')'
    INTO   v_falta
    FROM   tmp_saldo_afectada AS a
    JOIN   tmp_saldo_mes      AS m ON m.anio_mes >= a.mes_desde
    LEFT   JOIN gold.fact_tipo_cambio AS tc
           ON tc.fecha_key = m.fecha_key_cierre AND tc.moneda_key = a.moneda_key
    WHERE  tc.tipo_cambio_crc IS NULL
    ORDER  BY m.anio_mes, a.cuenta_key
    LIMIT  1;
    IF v_falta IS NOT NULL THEN
        RAISE EXCEPTION 'gold.load_fact_saldo_cuenta: falta tipo de cambio para %. Cargar antes fact_tipo_cambio.',
                        v_falta;
    END IF;

    -- 5) Validar tipo de cambio diario para movimientos en moneda distinta a la de la cuenta
    SELECT 'fecha_key ' || ft.fecha_key || ' moneda_key ' || a.moneda_key
           || ' (transacción ' || ft.id_transaccion || ')'
    INTO   v_falta
    FROM   gold.fact_transaccion AS ft
    JOIN   tmp_saldo_afectada    AS a
           ON a.cuenta_key = ft.cuenta_key
          AND (ft.fecha_key / 100) >= a.mes_desde
    LEFT   JOIN gold.fact_tipo_cambio AS tc
           ON tc.fecha_key = ft.fecha_key AND tc.moneda_key = a.moneda_key
    WHERE  ft.estado = 'A'
      AND  ft.transaccion_key <= v_hasta
      AND  ft.moneda_key <> a.moneda_key
      AND  tc.tipo_cambio_crc IS NULL
    ORDER  BY ft.transaccion_key
    LIMIT  1;
    IF v_falta IS NOT NULL THEN
        RAISE EXCEPTION 'gold.load_fact_saldo_cuenta: falta tipo de cambio diario para conversión en %.',
                        v_falta;
    END IF;

    -- 6) Borrar solo desde el primer mes afectado de cada cuenta afectada
    DELETE FROM gold.fact_saldo_cuenta AS f
    USING  tmp_saldo_afectada AS a
    WHERE  f.cuenta_key = a.cuenta_key
      AND  f.anio_mes  >= a.mes_desde;

    -- 7) Recalcular serie mensual por cuenta afectada y convertir al tipo de cambio de cierre
    INSERT INTO gold.fact_saldo_cuenta
           (cuenta_key, anio_mes, fecha_key_cierre, moneda_key,
            saldo_inicial, total_creditos, total_debitos, saldo_final,
            tipo_cambio_cierre, saldo_inicial_crc, total_creditos_crc,
            total_debitos_crc, saldo_final_crc, cantidad_movimientos, dwh_batch_id)
    WITH mov_mes AS (
        SELECT ft.cuenta_key,
               (ft.fecha_key / 100)::integer AS anio_mes,
               coalesce(sum(CASE WHEN ft.naturaleza = 'C' THEN
                   CASE WHEN ft.moneda_key = a.moneda_key THEN ft.monto_original
                        ELSE round(ft.monto_crc / tc_cta.tipo_cambio_crc, 2) END
               ELSE 0 END), 0)::numeric(18,2) AS total_creditos,
               coalesce(sum(CASE WHEN ft.naturaleza = 'D' THEN
                   CASE WHEN ft.moneda_key = a.moneda_key THEN ft.monto_original
                        ELSE round(ft.monto_crc / tc_cta.tipo_cambio_crc, 2) END
               ELSE 0 END), 0)::numeric(18,2) AS total_debitos,
               count(*)::integer AS cantidad_movimientos
        FROM   gold.fact_transaccion AS ft
        JOIN   tmp_saldo_afectada    AS a
               ON a.cuenta_key = ft.cuenta_key
              AND (ft.fecha_key / 100) >= a.mes_desde
        LEFT   JOIN gold.fact_tipo_cambio AS tc_cta
               ON tc_cta.fecha_key = ft.fecha_key
              AND tc_cta.moneda_key = a.moneda_key
              AND ft.moneda_key <> a.moneda_key
        WHERE  ft.estado = 'A'
          AND  ft.transaccion_key <= v_hasta
        GROUP  BY ft.cuenta_key, (ft.fecha_key / 100)
    ),
    serie AS (
        SELECT a.cuenta_key,
               m.anio_mes,
               m.fecha_key_cierre,
               a.moneda_key,
               coalesce(mm.total_creditos, 0::numeric(18,2)) AS total_creditos,
               coalesce(mm.total_debitos,  0::numeric(18,2)) AS total_debitos,
               coalesce(mm.cantidad_movimientos, 0)          AS cantidad_movimientos,
               (a.apertura
                + sum(coalesce(mm.total_creditos, 0) - coalesce(mm.total_debitos, 0))
                  OVER (PARTITION BY a.cuenta_key ORDER BY m.anio_mes))::numeric(18,2)
                                                             AS saldo_final,
               tc.tipo_cambio_crc                            AS tipo_cambio_cierre
        FROM   tmp_saldo_afectada     AS a
        JOIN   tmp_saldo_mes          AS m  ON m.anio_mes >= a.mes_desde
        JOIN   gold.fact_tipo_cambio  AS tc ON tc.fecha_key = m.fecha_key_cierre AND tc.moneda_key = a.moneda_key
        LEFT   JOIN mov_mes           AS mm ON mm.cuenta_key = a.cuenta_key AND mm.anio_mes = m.anio_mes
    )
    SELECT s.cuenta_key,
           s.anio_mes,
           s.fecha_key_cierre,
           s.moneda_key,
           (s.saldo_final - s.total_creditos + s.total_debitos)::numeric(18,2) AS saldo_inicial,
           s.total_creditos,
           s.total_debitos,
           s.saldo_final,
           s.tipo_cambio_cierre,
           round((s.saldo_final - s.total_creditos + s.total_debitos) * s.tipo_cambio_cierre, 2),
           round(s.total_creditos * s.tipo_cambio_cierre, 2),
           round(s.total_debitos  * s.tipo_cambio_cierre, 2),
           round(s.saldo_final    * s.tipo_cambio_cierre, 2),
           s.cantidad_movimientos,
           v_batch_id
    FROM   serie AS s
    ORDER  BY s.cuenta_key, s.anio_mes;

    -- 8) Marca de agua (misma transacción)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.fact_saldo_cuenta';
END;
$$;

/* Prueba rápida (antes: dim_fecha, dim_saldo_cuenta, fact_tipo_cambio y fact_transaccion):
   CALL gold.load_fact_saldo_cuenta();   -- 1ª vez: 3 848 filas (296 cuentas x 13 meses)
   CALL gold.load_fact_saldo_cuenta();   -- 2ª vez: sin cambios
   SELECT count(*), count(DISTINCT cuenta_key) AS cuentas, min(anio_mes) AS desde, max(anio_mes) AS hasta
   FROM gold.fact_saldo_cuenta;
*/
