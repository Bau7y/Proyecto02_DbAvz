-- =============================================================================
-- sql/06_pruebas/03_reejecucion.sql
-- Objetivo    : Verificar idempotencia: ejecutar CALL etl.load_all() una segunda
--               vez sin cambios en las fuentes no inserta ni modifica filas, no
--               crea duplicados y no altera las marcas de agua.
-- Depende de  : CALL etl.load_all(); ejecutado previamente
-- Esperado    : diferencias = 0 en todas las tablas; 0 duplicados; marcas de
--               agua sin cambio (ultimo_valor y fecha_ultima_carga iguales)
-- Nota        : No modifica los datos fuente. Usa tablas temporales de sesión
--               para comparar el estado antes y después de la re-ejecución.
-- =============================================================================

-- 1) Guardar conteos y último lote (dwh_batch_id) antes de re-ejecutar
DROP TABLE IF EXISTS tmp_re_conteos_antes;
CREATE TEMP TABLE tmp_re_conteos_antes AS
SELECT  1 AS orden, 'bronze.bfn_moneda'                 AS tabla, count(*) AS filas, max(dwh_batch_id) AS max_batch FROM bronze.bfn_moneda
UNION ALL SELECT  2, 'bronze.bfn_tipo_transaccion',       count(*), max(dwh_batch_id) FROM bronze.bfn_tipo_transaccion
UNION ALL SELECT  3, 'bronze.bfn_cliente',                count(*), max(dwh_batch_id) FROM bronze.bfn_cliente
UNION ALL SELECT  4, 'bronze.bfn_cuenta',                 count(*), max(dwh_batch_id) FROM bronze.bfn_cuenta
UNION ALL SELECT  5, 'bronze.bfn_saldo_inicial_cuenta',   count(*), max(dwh_batch_id) FROM bronze.bfn_saldo_inicial_cuenta
UNION ALL SELECT  6, 'bronze.bfn_transaccion',            count(*), max(dwh_batch_id) FROM bronze.bfn_transaccion
UNION ALL SELECT  7, 'bronze.csv_tipo_cambio',            count(*), max(dwh_batch_id) FROM bronze.csv_tipo_cambio
UNION ALL SELECT  8, 'bronze.xlsx_sucursales',            count(*), max(dwh_batch_id) FROM bronze.xlsx_sucursales
UNION ALL SELECT  9, 'silver.bfn_moneda',                 count(*), max(dwh_batch_id) FROM silver.bfn_moneda
UNION ALL SELECT 10, 'silver.bfn_tipo_transaccion',       count(*), max(dwh_batch_id) FROM silver.bfn_tipo_transaccion
UNION ALL SELECT 11, 'silver.xlsx_sucursales',            count(*), max(dwh_batch_id) FROM silver.xlsx_sucursales
UNION ALL SELECT 12, 'silver.csv_tipo_cambio',            count(*), max(dwh_batch_id) FROM silver.csv_tipo_cambio
UNION ALL SELECT 13, 'silver.bfn_cliente',                count(*), max(dwh_batch_id) FROM silver.bfn_cliente
UNION ALL SELECT 14, 'silver.bfn_cuenta',                 count(*), max(dwh_batch_id) FROM silver.bfn_cuenta
UNION ALL SELECT 15, 'silver.bfn_saldo_inicial_cuenta',   count(*), max(dwh_batch_id) FROM silver.bfn_saldo_inicial_cuenta
UNION ALL SELECT 16, 'silver.bfn_transaccion',            count(*), max(dwh_batch_id) FROM silver.bfn_transaccion
UNION ALL SELECT 17, 'gold.dim_fecha',                    count(*), max(dwh_batch_id) FROM gold.dim_fecha
UNION ALL SELECT 18, 'gold.dim_moneda',                   count(*), max(dwh_batch_id) FROM gold.dim_moneda
UNION ALL SELECT 19, 'gold.dim_sucursal',                 count(*), max(dwh_batch_id) FROM gold.dim_sucursal
UNION ALL SELECT 20, 'gold.dim_tipo_transaccion',         count(*), max(dwh_batch_id) FROM gold.dim_tipo_transaccion
UNION ALL SELECT 21, 'gold.dim_cliente',                  count(*), max(dwh_batch_id) FROM gold.dim_cliente
UNION ALL SELECT 22, 'gold.dim_cuenta',                   count(*), max(dwh_batch_id) FROM gold.dim_cuenta
UNION ALL SELECT 23, 'gold.dim_saldo_cuenta',             count(*), max(dwh_batch_id) FROM gold.dim_saldo_cuenta
UNION ALL SELECT 24, 'gold.fact_tipo_cambio',             count(*), max(dwh_batch_id) FROM gold.fact_tipo_cambio
UNION ALL SELECT 25, 'gold.fact_transaccion',             count(*), max(dwh_batch_id) FROM gold.fact_transaccion
UNION ALL SELECT 26, 'gold.fact_saldo_cuenta',            count(*), max(dwh_batch_id) FROM gold.fact_saldo_cuenta;

-- 2) Guardar marcas de agua antes de re-ejecutar
DROP TABLE IF EXISTS tmp_re_marcas_antes;
CREATE TEMP TABLE tmp_re_marcas_antes AS
SELECT proceso, ultimo_valor, fecha_ultima_carga
FROM   ctl.control_carga;

-- 3) Re-ejecutar el flujo completo
CALL etl.load_all();

-- 4) Comparar conteos y último lote antes vs después (esperado: diff = 0 y mismo batch)
WITH despues (orden, tabla, filas, max_batch) AS (
    SELECT  1, 'bronze.bfn_moneda',                 count(*), max(dwh_batch_id) FROM bronze.bfn_moneda
    UNION ALL SELECT  2, 'bronze.bfn_tipo_transaccion',       count(*), max(dwh_batch_id) FROM bronze.bfn_tipo_transaccion
    UNION ALL SELECT  3, 'bronze.bfn_cliente',                count(*), max(dwh_batch_id) FROM bronze.bfn_cliente
    UNION ALL SELECT  4, 'bronze.bfn_cuenta',                 count(*), max(dwh_batch_id) FROM bronze.bfn_cuenta
    UNION ALL SELECT  5, 'bronze.bfn_saldo_inicial_cuenta',   count(*), max(dwh_batch_id) FROM bronze.bfn_saldo_inicial_cuenta
    UNION ALL SELECT  6, 'bronze.bfn_transaccion',            count(*), max(dwh_batch_id) FROM bronze.bfn_transaccion
    UNION ALL SELECT  7, 'bronze.csv_tipo_cambio',            count(*), max(dwh_batch_id) FROM bronze.csv_tipo_cambio
    UNION ALL SELECT  8, 'bronze.xlsx_sucursales',            count(*), max(dwh_batch_id) FROM bronze.xlsx_sucursales
    UNION ALL SELECT  9, 'silver.bfn_moneda',                 count(*), max(dwh_batch_id) FROM silver.bfn_moneda
    UNION ALL SELECT 10, 'silver.bfn_tipo_transaccion',       count(*), max(dwh_batch_id) FROM silver.bfn_tipo_transaccion
    UNION ALL SELECT 11, 'silver.xlsx_sucursales',            count(*), max(dwh_batch_id) FROM silver.xlsx_sucursales
    UNION ALL SELECT 12, 'silver.csv_tipo_cambio',            count(*), max(dwh_batch_id) FROM silver.csv_tipo_cambio
    UNION ALL SELECT 13, 'silver.bfn_cliente',                count(*), max(dwh_batch_id) FROM silver.bfn_cliente
    UNION ALL SELECT 14, 'silver.bfn_cuenta',                 count(*), max(dwh_batch_id) FROM silver.bfn_cuenta
    UNION ALL SELECT 15, 'silver.bfn_saldo_inicial_cuenta',   count(*), max(dwh_batch_id) FROM silver.bfn_saldo_inicial_cuenta
    UNION ALL SELECT 16, 'silver.bfn_transaccion',            count(*), max(dwh_batch_id) FROM silver.bfn_transaccion
    UNION ALL SELECT 17, 'gold.dim_fecha',                    count(*), max(dwh_batch_id) FROM gold.dim_fecha
    UNION ALL SELECT 18, 'gold.dim_moneda',                   count(*), max(dwh_batch_id) FROM gold.dim_moneda
    UNION ALL SELECT 19, 'gold.dim_sucursal',                 count(*), max(dwh_batch_id) FROM gold.dim_sucursal
    UNION ALL SELECT 20, 'gold.dim_tipo_transaccion',         count(*), max(dwh_batch_id) FROM gold.dim_tipo_transaccion
    UNION ALL SELECT 21, 'gold.dim_cliente',                  count(*), max(dwh_batch_id) FROM gold.dim_cliente
    UNION ALL SELECT 22, 'gold.dim_cuenta',                   count(*), max(dwh_batch_id) FROM gold.dim_cuenta
    UNION ALL SELECT 23, 'gold.dim_saldo_cuenta',             count(*), max(dwh_batch_id) FROM gold.dim_saldo_cuenta
    UNION ALL SELECT 24, 'gold.fact_tipo_cambio',             count(*), max(dwh_batch_id) FROM gold.fact_tipo_cambio
    UNION ALL SELECT 25, 'gold.fact_transaccion',             count(*), max(dwh_batch_id) FROM gold.fact_transaccion
    UNION ALL SELECT 26, 'gold.fact_saldo_cuenta',            count(*), max(dwh_batch_id) FROM gold.fact_saldo_cuenta
)
SELECT a.tabla,
       a.filas               AS antes,
       d.filas               AS despues,
       d.filas - a.filas     AS diferencia,
       CASE WHEN a.filas = d.filas AND a.max_batch IS NOT DISTINCT FROM d.max_batch
            THEN 'OK' ELSE 'FALLA' END AS resultado
FROM   tmp_re_conteos_antes AS a
JOIN   despues              AS d ON d.tabla = a.tabla
ORDER  BY a.orden;

-- 5) Comparar marcas de agua (esperado: 0 cambios)
SELECT a.proceso,
       a.ultimo_valor                                          AS marca_antes,
       c.ultimo_valor                                          AS marca_despues,
       c.ultimo_valor - a.ultimo_valor                         AS diferencia,
       CASE WHEN a.ultimo_valor = c.ultimo_valor
             AND a.fecha_ultima_carga IS NOT DISTINCT FROM c.fecha_ultima_carga
            THEN 'OK' ELSE 'FALLA' END                         AS resultado
FROM   tmp_re_marcas_antes AS a
JOIN   ctl.control_carga   AS c ON c.proceso = a.proceso
ORDER  BY a.proceso;

-- 6) Verificar 0 duplicados en llaves de negocio principales
SELECT verificacion, duplicados,
       CASE WHEN duplicados = 0 THEN 'OK' ELSE 'FALLA' END AS resultado
FROM (
    SELECT 'silver.bfn_transaccion (id_transaccion)' AS verificacion,
           count(*) - count(DISTINCT id_transaccion) AS duplicados
    FROM   silver.bfn_transaccion
    UNION ALL
    SELECT 'silver.bfn_transaccion (numero_referencia)',
           count(*) - count(DISTINCT numero_referencia)
    FROM   silver.bfn_transaccion
    UNION ALL
    SELECT 'gold.fact_transaccion (id_transaccion, tipo_movimiento)',
           count(*) - count(DISTINCT (id_transaccion, tipo_movimiento))
    FROM   gold.fact_transaccion
    UNION ALL
    SELECT 'gold.fact_tipo_cambio (fecha_key, moneda_key)',
           count(*) - count(DISTINCT (fecha_key, moneda_key))
    FROM   gold.fact_tipo_cambio
    UNION ALL
    SELECT 'gold.fact_saldo_cuenta (cuenta_key, anio_mes)',
           count(*) - count(DISTINCT (cuenta_key, anio_mes))
    FROM   gold.fact_saldo_cuenta
) AS v;

DROP TABLE IF EXISTS tmp_re_conteos_antes;
DROP TABLE IF EXISTS tmp_re_marcas_antes;
