-- =============================================================================
-- sql/06_pruebas/02_aceptacion.sql
-- Objetivo    : Verificar los conteos esperados de todas las capas (Bronze,
--               Silver y Gold) y el desglose de transacciones descartadas por
--               regla V01-V11 después de la carga inicial.
-- Depende de  : CALL etl.load_all(); ejecutado sobre la carga inicial
-- Esperado    : Todo OK (0 filas con FALLA); 77 transacciones descartadas
--               (V01=1, V02=2, V03=1, V04=1, V06=67, V07=1, V08=1, V09=1, V11=2)
-- Nota        : Solo lectura. Al no existir tablas de auditoría ni rechazados,
--               el desglose por regla se evalúa directamente sobre Bronze.
-- =============================================================================

-- 1) Conteos por tabla (Bronze, Silver y Gold)
WITH conteos (orden, tabla, esperado, obtenido) AS (
    -- Bronze
    SELECT  1, 'bronze.bfn_moneda',                 4,    (SELECT count(*) FROM bronze.bfn_moneda)
    UNION ALL
    SELECT  2, 'bronze.bfn_tipo_transaccion',       5,    (SELECT count(*) FROM bronze.bfn_tipo_transaccion)
    UNION ALL
    SELECT  3, 'bronze.bfn_cliente',              200,    (SELECT count(*) FROM bronze.bfn_cliente)
    UNION ALL
    SELECT  4, 'bronze.bfn_cuenta',               300,    (SELECT count(*) FROM bronze.bfn_cuenta)
    UNION ALL
    SELECT  5, 'bronze.bfn_saldo_inicial_cuenta', 300,    (SELECT count(*) FROM bronze.bfn_saldo_inicial_cuenta)
    UNION ALL
    SELECT  6, 'bronze.bfn_transaccion',         4999,    (SELECT count(*) FROM bronze.bfn_transaccion)
    UNION ALL
    SELECT  7, 'bronze.csv_tipo_cambio',          730,    (SELECT count(*) FROM bronze.csv_tipo_cambio)
    UNION ALL
    SELECT  8, 'bronze.xlsx_sucursales',           10,    (SELECT count(*) FROM bronze.xlsx_sucursales)
    -- Silver
    UNION ALL
    SELECT  9, 'silver.bfn_moneda',                 4,    (SELECT count(*) FROM silver.bfn_moneda)
    UNION ALL
    SELECT 10, 'silver.bfn_tipo_transaccion',       5,    (SELECT count(*) FROM silver.bfn_tipo_transaccion)
    UNION ALL
    SELECT 11, 'silver.xlsx_sucursales',           10,    (SELECT count(*) FROM silver.xlsx_sucursales)
    UNION ALL
    SELECT 12, 'silver.csv_tipo_cambio',         1188,    (SELECT count(*) FROM silver.csv_tipo_cambio)
    UNION ALL
    SELECT 13, 'silver.bfn_cliente',              198,    (SELECT count(*) FROM silver.bfn_cliente)
    UNION ALL
    SELECT 14, 'silver.bfn_cuenta',               296,    (SELECT count(*) FROM silver.bfn_cuenta)
    UNION ALL
    SELECT 15, 'silver.bfn_saldo_inicial_cuenta', 296,    (SELECT count(*) FROM silver.bfn_saldo_inicial_cuenta)
    UNION ALL
    SELECT 16, 'silver.bfn_transaccion',         4922,    (SELECT count(*) FROM silver.bfn_transaccion)
    -- Gold
    UNION ALL
    SELECT 17, 'gold.dim_fecha',                 1096,    (SELECT count(*) FROM gold.dim_fecha)
    UNION ALL
    SELECT 18, 'gold.dim_moneda',                   4,    (SELECT count(*) FROM gold.dim_moneda)
    UNION ALL
    SELECT 19, 'gold.dim_sucursal',                10,    (SELECT count(*) FROM gold.dim_sucursal)
    UNION ALL
    SELECT 20, 'gold.dim_tipo_transaccion',         5,    (SELECT count(*) FROM gold.dim_tipo_transaccion)
    UNION ALL
    SELECT 21, 'gold.dim_cliente',                198,    (SELECT count(*) FROM gold.dim_cliente)
    UNION ALL
    SELECT 22, 'gold.dim_cuenta',                 296,    (SELECT count(*) FROM gold.dim_cuenta)
    UNION ALL
    SELECT 23, 'gold.dim_saldo_cuenta',           296,    (SELECT count(*) FROM gold.dim_saldo_cuenta)
    UNION ALL
    SELECT 24, 'gold.fact_tipo_cambio',          1188,    (SELECT count(*) FROM gold.fact_tipo_cambio)
    UNION ALL
    SELECT 25, 'gold.fact_transaccion',          5918,    (SELECT count(*) FROM gold.fact_transaccion)
    UNION ALL
    SELECT 26, 'gold.fact_transaccion (ORIGEN)', 4922,    (SELECT count(*) FROM gold.fact_transaccion WHERE tipo_movimiento = 'ORIGEN')
    UNION ALL
    SELECT 27, 'gold.fact_transaccion (DESTINO)', 996,    (SELECT count(*) FROM gold.fact_transaccion WHERE tipo_movimiento = 'DESTINO')
    UNION ALL
    SELECT 28, 'gold.fact_saldo_cuenta',         3848,    (SELECT count(*) FROM gold.fact_saldo_cuenta)
)
SELECT tabla,
       esperado,
       obtenido,
       CASE WHEN obtenido = esperado THEN 'OK' ELSE 'FALLA' END AS resultado
FROM   conteos
ORDER  BY orden;

-- 2) Desglose de transacciones descartadas en Silver por regla V01-V11
WITH historial AS (
    SELECT h.dwh_bronze_id,
           (h.ref IS NOT NULL
            AND row_number() OVER (PARTITION BY h.ref ORDER BY h.id_transaccion, h.dwh_bronze_id) > 1)
                                                                   AS ref_repetida,
           (h.id_transaccion IS NOT NULL
            AND row_number() OVER (PARTITION BY h.id_transaccion ORDER BY h.dwh_bronze_id) > 1)
                                                                   AS id_repetido
    FROM  (SELECT b.dwh_bronze_id, b.id_transaccion,
                  nullif(btrim(b.numero_referencia), '') AS ref
           FROM   bronze.bfn_transaccion AS b) AS h
),
limpio AS (
    SELECT b.dwh_bronze_id, b.id_transaccion, b.id_cuenta_origen, b.id_cuenta_destino,
           nullif(upper(btrim(b.codigo_sucursal)), '')  AS codigo_sucursal,
           b.id_tipo_transaccion, b.id_moneda,
           ctl.fn_try_timestamp(b.fecha_transaccion)    AS fecha_transaccion,
           b.monto,
           nullif(btrim(b.numero_referencia), '')       AS numero_referencia,
           nullif(upper(btrim(b.estado)), '')           AS estado,
           hi.ref_repetida, hi.id_repetido
    FROM   bronze.bfn_transaccion AS b
    JOIN   historial AS hi ON hi.dwh_bronze_id = b.dwh_bronze_id
),
evaluada AS (
    SELECT CASE
               WHEN l.ref_repetida OR l.id_repetido                       THEN 'V01'
               WHEN l.monto IS NULL OR l.monto <= 0                       THEN 'V02'
               WHEN l.fecha_transaccion IS NULL                           THEN 'V03'
               WHEN l.id_cuenta_origen IS NULL OR l.id_tipo_transaccion IS NULL
                    OR l.id_moneda IS NULL OR l.numero_referencia IS NULL
                    OR l.estado IS NULL                                   THEN 'V04'
               WHEN tt.id_tipo_transaccion IS NULL                        THEN 'V05'
               WHEN co.id_cuenta IS NULL                                  THEN 'V06'
               WHEN tt.requiere_destino AND cd.id_cuenta IS NULL          THEN 'V07'
               WHEN tt.requiere_destino
                    AND l.id_cuenta_origen = l.id_cuenta_destino          THEN 'V08'
               WHEN su.codigo_sucursal IS NULL                            THEN 'V09'
               WHEN mo.id_moneda IS NULL                                  THEN 'V10'
               WHEN NOT EXISTS (SELECT 1 FROM silver.csv_tipo_cambio AS tc
                                WHERE tc.codigo_moneda = mo.codigo_iso
                                  AND tc.fecha_tipo_cambio = l.fecha_transaccion::date)
                                                                          THEN 'V11'
           END AS regla
    FROM   limpio AS l
    LEFT JOIN silver.bfn_tipo_transaccion AS tt ON tt.id_tipo_transaccion = l.id_tipo_transaccion
    LEFT JOIN silver.bfn_cuenta           AS co ON co.id_cuenta = l.id_cuenta_origen
    LEFT JOIN silver.bfn_cuenta           AS cd ON cd.id_cuenta = l.id_cuenta_destino
    LEFT JOIN silver.xlsx_sucursales      AS su ON su.codigo_sucursal = l.codigo_sucursal
    LEFT JOIN silver.bfn_moneda           AS mo ON mo.id_moneda = l.id_moneda
),
esperado (regla, esperado) AS (
    VALUES ('V01',  1), ('V02',  2), ('V03',  1), ('V04',  1),
           ('V05',  0), ('V06', 67), ('V07',  1), ('V08',  1),
           ('V09',  1), ('V10',  0), ('V11',  2)
),
obtenido AS (
    SELECT regla, count(*) AS filas
    FROM   evaluada
    WHERE  regla IS NOT NULL
    GROUP  BY regla
)
SELECT e.regla,
       e.esperado,
       coalesce(o.filas, 0) AS obtenido,
       CASE WHEN coalesce(o.filas, 0) = e.esperado THEN 'OK' ELSE 'FALLA' END AS resultado
FROM   esperado AS e
LEFT   JOIN obtenido AS o ON o.regla = e.regla
ORDER  BY e.regla;
