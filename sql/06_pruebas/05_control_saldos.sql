-- =============================================================================
-- sql/06_pruebas/05_control_saldos.sql
-- Objetivo    : Recalcular todos los saldos mensuales desde cero a partir de
--               dim_saldo_cuenta, fact_transaccion y fact_tipo_cambio, y
--               comparar fila por fila y columna por columna contra
--               gold.fact_saldo_cuenta.
-- Depende de  : CALL etl.load_all(); (funciona antes o después de 04_incremental.sql)
-- Esperado    : 0 diferencias (resultado = OK; la consulta de detalle devuelve 0 filas)
-- Nota        : Solo lectura. Valida que el cálculo incremental coincide con el
--               recalculado completo desde el saldo inicial de cada cuenta.
-- =============================================================================

-- 1) Resumen de control de saldos (esperado: filas_con_diferencia = 0, OK)
WITH cuenta_base AS (
    SELECT DISTINCT ON (s.cuenta_key)
           s.cuenta_key,
           s.moneda_key,
           s.saldo_inicial,
           to_char(s.fecha_saldo_inicial, 'YYYYMM')::integer AS mes_inicial
    FROM   gold.dim_saldo_cuenta AS s
    ORDER  BY s.cuenta_key, s.fecha_saldo_inicial, s.id_saldo_inicial
),
meses AS (
    SELECT (df.anio * 100 + df.mes)::integer AS anio_mes,
           df.fecha_key                      AS fecha_key_cierre
    FROM   gold.dim_fecha AS df
    WHERE  extract(day FROM df.fecha + 1) = 1
      AND  df.fecha_key <= (SELECT max(fecha_key) FROM gold.fact_tipo_cambio)
),
mov_mes AS (
    SELECT ft.cuenta_key,
           (ft.fecha_key / 100)::integer AS anio_mes,
           coalesce(sum(CASE WHEN ft.naturaleza = 'C' THEN
               CASE WHEN ft.moneda_key = c.moneda_key THEN ft.monto_original
                    ELSE round(ft.monto_crc / tc_cta.tipo_cambio_crc, 2) END
           ELSE 0 END), 0)::numeric(18,2) AS total_creditos,
           coalesce(sum(CASE WHEN ft.naturaleza = 'D' THEN
               CASE WHEN ft.moneda_key = c.moneda_key THEN ft.monto_original
                    ELSE round(ft.monto_crc / tc_cta.tipo_cambio_crc, 2) END
           ELSE 0 END), 0)::numeric(18,2) AS total_debitos,
           count(*)::integer AS cantidad_movimientos
    FROM   gold.fact_transaccion AS ft
    JOIN   cuenta_base           AS c ON c.cuenta_key = ft.cuenta_key
    LEFT   JOIN gold.fact_tipo_cambio AS tc_cta
           ON tc_cta.fecha_key = ft.fecha_key
          AND tc_cta.moneda_key = c.moneda_key
          AND ft.moneda_key <> c.moneda_key
    WHERE  ft.estado = 'A'
      AND  (ft.fecha_key / 100) >= c.mes_inicial
    GROUP  BY ft.cuenta_key, (ft.fecha_key / 100)
),
serie AS (
    SELECT c.cuenta_key,
           m.anio_mes,
           m.fecha_key_cierre,
           c.moneda_key,
           coalesce(mm.total_creditos, 0::numeric(18,2)) AS total_creditos,
           coalesce(mm.total_debitos,  0::numeric(18,2)) AS total_debitos,
           coalesce(mm.cantidad_movimientos, 0)          AS cantidad_movimientos,
           (c.saldo_inicial
            + sum(coalesce(mm.total_creditos, 0) - coalesce(mm.total_debitos, 0))
              OVER (PARTITION BY c.cuenta_key ORDER BY m.anio_mes))::numeric(18,2)
                                                         AS saldo_final,
           tc.tipo_cambio_crc                            AS tipo_cambio_cierre
    FROM   cuenta_base          AS c
    JOIN   meses                AS m  ON m.anio_mes >= c.mes_inicial
    JOIN   gold.fact_tipo_cambio AS tc ON tc.fecha_key = m.fecha_key_cierre AND tc.moneda_key = c.moneda_key
    LEFT   JOIN mov_mes         AS mm ON mm.cuenta_key = c.cuenta_key AND mm.anio_mes = m.anio_mes
),
recalculado AS (
    SELECT s.cuenta_key,
           s.anio_mes,
           s.fecha_key_cierre,
           s.moneda_key,
           (s.saldo_final - s.total_creditos + s.total_debitos)::numeric(18,2) AS saldo_inicial,
           s.total_creditos,
           s.total_debitos,
           s.saldo_final,
           s.tipo_cambio_cierre,
           round((s.saldo_final - s.total_creditos + s.total_debitos) * s.tipo_cambio_cierre, 2) AS saldo_inicial_crc,
           round(s.total_creditos * s.tipo_cambio_cierre, 2)                                     AS total_creditos_crc,
           round(s.total_debitos  * s.tipo_cambio_cierre, 2)                                     AS total_debitos_crc,
           round(s.saldo_final    * s.tipo_cambio_cierre, 2)                                     AS saldo_final_crc,
           s.cantidad_movimientos
    FROM   serie AS s
),
diferencias AS (
    SELECT coalesce(r.cuenta_key, f.cuenta_key) AS cuenta_key,
           coalesce(r.anio_mes,   f.anio_mes)   AS anio_mes,
           CASE
               WHEN f.cuenta_key IS NULL THEN 'Falta en fact_saldo_cuenta'
               WHEN r.cuenta_key IS NULL THEN 'Sobra en fact_saldo_cuenta'
               ELSE 'Valores distintos'
           END AS motivo
    FROM   recalculado            AS r
    FULL   OUTER JOIN gold.fact_saldo_cuenta AS f
           ON f.cuenta_key = r.cuenta_key AND f.anio_mes = r.anio_mes
    WHERE  f.cuenta_key IS NULL
       OR  r.cuenta_key IS NULL
       OR  (r.fecha_key_cierre, r.moneda_key, r.saldo_inicial, r.total_creditos,
            r.total_debitos, r.saldo_final, r.tipo_cambio_cierre,
            r.saldo_inicial_crc, r.total_creditos_crc, r.total_debitos_crc,
            r.saldo_final_crc, r.cantidad_movimientos)
           IS DISTINCT FROM
           (f.fecha_key_cierre, f.moneda_key, f.saldo_inicial, f.total_creditos,
            f.total_debitos, f.saldo_final, f.tipo_cambio_cierre,
            f.saldo_inicial_crc, f.total_creditos_crc, f.total_debitos_crc,
            f.saldo_final_crc, f.cantidad_movimientos)
)
SELECT (SELECT count(*) FROM recalculado)            AS filas_recalculadas,
       (SELECT count(*) FROM gold.fact_saldo_cuenta) AS filas_en_fact,
       (SELECT count(*) FROM diferencias)            AS filas_con_diferencia,
       CASE WHEN (SELECT count(*) FROM diferencias) = 0
            THEN 'OK' ELSE 'FALLA' END               AS resultado;

-- 2) Detalle de diferencias (esperado: 0 filas)
WITH cuenta_base AS (
    SELECT DISTINCT ON (s.cuenta_key)
           s.cuenta_key, s.moneda_key, s.saldo_inicial,
           to_char(s.fecha_saldo_inicial, 'YYYYMM')::integer AS mes_inicial
    FROM   gold.dim_saldo_cuenta AS s
    ORDER  BY s.cuenta_key, s.fecha_saldo_inicial, s.id_saldo_inicial
),
meses AS (
    SELECT (df.anio * 100 + df.mes)::integer AS anio_mes, df.fecha_key AS fecha_key_cierre
    FROM   gold.dim_fecha AS df
    WHERE  extract(day FROM df.fecha + 1) = 1
      AND  df.fecha_key <= (SELECT max(fecha_key) FROM gold.fact_tipo_cambio)
),
mov_mes AS (
    SELECT ft.cuenta_key,
           (ft.fecha_key / 100)::integer AS anio_mes,
           coalesce(sum(CASE WHEN ft.naturaleza = 'C' THEN
               CASE WHEN ft.moneda_key = c.moneda_key THEN ft.monto_original
                    ELSE round(ft.monto_crc / tc_cta.tipo_cambio_crc, 2) END
           ELSE 0 END), 0)::numeric(18,2) AS total_creditos,
           coalesce(sum(CASE WHEN ft.naturaleza = 'D' THEN
               CASE WHEN ft.moneda_key = c.moneda_key THEN ft.monto_original
                    ELSE round(ft.monto_crc / tc_cta.tipo_cambio_crc, 2) END
           ELSE 0 END), 0)::numeric(18,2) AS total_debitos,
           count(*)::integer AS cantidad_movimientos
    FROM   gold.fact_transaccion AS ft
    JOIN   cuenta_base           AS c ON c.cuenta_key = ft.cuenta_key
    LEFT   JOIN gold.fact_tipo_cambio AS tc_cta
           ON tc_cta.fecha_key = ft.fecha_key
          AND tc_cta.moneda_key = c.moneda_key
          AND ft.moneda_key <> c.moneda_key
    WHERE  ft.estado = 'A'
      AND  (ft.fecha_key / 100) >= c.mes_inicial
    GROUP  BY ft.cuenta_key, (ft.fecha_key / 100)
),
serie AS (
    SELECT c.cuenta_key, m.anio_mes, m.fecha_key_cierre, c.moneda_key,
           coalesce(mm.total_creditos, 0::numeric(18,2)) AS total_creditos,
           coalesce(mm.total_debitos,  0::numeric(18,2)) AS total_debitos,
           coalesce(mm.cantidad_movimientos, 0)          AS cantidad_movimientos,
           (c.saldo_inicial
            + sum(coalesce(mm.total_creditos, 0) - coalesce(mm.total_debitos, 0))
              OVER (PARTITION BY c.cuenta_key ORDER BY m.anio_mes))::numeric(18,2)
                                                         AS saldo_final,
           tc.tipo_cambio_crc                            AS tipo_cambio_cierre
    FROM   cuenta_base          AS c
    JOIN   meses                AS m  ON m.anio_mes >= c.mes_inicial
    JOIN   gold.fact_tipo_cambio AS tc ON tc.fecha_key = m.fecha_key_cierre AND tc.moneda_key = c.moneda_key
    LEFT   JOIN mov_mes         AS mm ON mm.cuenta_key = c.cuenta_key AND mm.anio_mes = m.anio_mes
),
recalculado AS (
    SELECT s.cuenta_key, s.anio_mes, s.fecha_key_cierre, s.moneda_key,
           (s.saldo_final - s.total_creditos + s.total_debitos)::numeric(18,2) AS saldo_inicial,
           s.total_creditos, s.total_debitos, s.saldo_final, s.tipo_cambio_cierre,
           round((s.saldo_final - s.total_creditos + s.total_debitos) * s.tipo_cambio_cierre, 2) AS saldo_inicial_crc,
           round(s.total_creditos * s.tipo_cambio_cierre, 2)                                     AS total_creditos_crc,
           round(s.total_debitos  * s.tipo_cambio_cierre, 2)                                     AS total_debitos_crc,
           round(s.saldo_final    * s.tipo_cambio_cierre, 2)                                     AS saldo_final_crc,
           s.cantidad_movimientos
    FROM   serie AS s
)
SELECT coalesce(r.cuenta_key, f.cuenta_key) AS cuenta_key,
       coalesce(r.anio_mes,   f.anio_mes)   AS anio_mes,
       r.saldo_final                        AS saldo_final_recalc,
       f.saldo_final                        AS saldo_final_fact,
       r.saldo_final_crc                    AS saldo_final_crc_recalc,
       f.saldo_final_crc                    AS saldo_final_crc_fact,
       r.cantidad_movimientos               AS movs_recalc,
       f.cantidad_movimientos               AS movs_fact
FROM   recalculado AS r
FULL   OUTER JOIN gold.fact_saldo_cuenta AS f
       ON f.cuenta_key = r.cuenta_key AND f.anio_mes = r.anio_mes
WHERE  f.cuenta_key IS NULL
   OR  r.cuenta_key IS NULL
   OR  (r.fecha_key_cierre, r.moneda_key, r.saldo_inicial, r.total_creditos,
        r.total_debitos, r.saldo_final, r.tipo_cambio_cierre,
        r.saldo_inicial_crc, r.total_creditos_crc, r.total_debitos_crc,
        r.saldo_final_crc, r.cantidad_movimientos)
       IS DISTINCT FROM
       (f.fecha_key_cierre, f.moneda_key, f.saldo_inicial, f.total_creditos,
        f.total_debitos, f.saldo_final, f.tipo_cambio_cierre,
        f.saldo_inicial_crc, f.total_creditos_crc, f.total_debitos_crc,
        f.saldo_final_crc, f.cantidad_movimientos)
ORDER  BY 1, 2;
