-- =============================================================================
-- sql/06_pruebas/04_incremental.sql
-- Objetivo    : Probar la carga incremental de punta a punta insertando 3
--               transacciones nuevas en operacional.transaccion (2 transferencias
--               y 1 depósito entre dos cuentas de la misma moneda en diciembre
--               2025) y ejecutando CALL etl.load_all().
-- Depende de  : CALL etl.load_all(); ejecutado previamente sobre la carga inicial
-- Esperado    : bronze.bfn_transaccion +3; silver.bfn_transaccion +3;
--               gold.fact_transaccion +5 (2 transferencias x 2 + 1 depósito);
--               gold.fact_saldo_cuenta recalcula solo esas 2 cuentas desde 202512
--               (4 filas con el dwh_batch_id más alto: 202512 y 202601).
-- Nota        : Modifica operacional.transaccion y las capas Medallion. Para
--               volver al estado inicial ejecutar 99_reiniciar.sql e instalar.sql.
-- =============================================================================

-- 1) Guardar conteos y el último lote de saldos antes de insertar
DROP TABLE IF EXISTS tmp_inc_antes;
CREATE TEMP TABLE tmp_inc_antes AS
SELECT (SELECT count(*) FROM bronze.bfn_transaccion)        AS bronze_tx,
       (SELECT count(*) FROM silver.bfn_transaccion)        AS silver_tx,
       (SELECT count(*) FROM gold.fact_transaccion)         AS fact_tx,
       (SELECT count(*) FROM gold.fact_saldo_cuenta)        AS fact_saldo,
       (SELECT max(dwh_batch_id) FROM gold.fact_saldo_cuenta) AS batch_saldo_antes;

-- 2) Seleccionar dos cuentas válidas de la misma moneda (CRC) y guardarlas
DROP TABLE IF EXISTS tmp_inc_cuentas;
CREATE TEMP TABLE tmp_inc_cuentas AS
SELECT row_number() OVER (ORDER BY c.id_cuenta) AS num,
       c.id_cuenta,
       dc.cuenta_key,
       c.codigo_sucursal,
       c.id_moneda
FROM   silver.bfn_cuenta AS c
JOIN   gold.dim_cuenta   AS dc ON dc.id_cuenta = c.id_cuenta
JOIN   silver.bfn_moneda AS m  ON m.id_moneda  = c.id_moneda
WHERE  m.es_base
ORDER  BY c.id_cuenta
LIMIT  2;

-- 3) Insertar 2 transferencias y 1 depósito en operacional.transaccion
DO $$
DECLARE
    v_max_id        bigint;
    v_cta1          bigint;
    v_cta2          bigint;
    v_suc1          varchar(10);
    v_suc2          varchar(10);
    v_id_moneda     integer;
    v_tipo_transf   integer;
    v_tipo_deposito integer;
BEGIN
    IF EXISTS (SELECT 1 FROM operacional.transaccion
               WHERE numero_referencia IN ('PRUEBA-INC-001', 'PRUEBA-INC-002', 'PRUEBA-INC-003')) THEN
        RAISE EXCEPTION 'Las transacciones PRUEBA-INC-001..003 ya existen en operacional.transaccion. Reiniciar primero con 99_reiniciar.sql e instalar.sql.';
    END IF;

    SELECT id_cuenta, codigo_sucursal, id_moneda INTO v_cta1, v_suc1, v_id_moneda
    FROM   tmp_inc_cuentas WHERE num = 1;
    SELECT id_cuenta, codigo_sucursal INTO v_cta2, v_suc2
    FROM   tmp_inc_cuentas WHERE num = 2;

    IF v_cta1 IS NULL OR v_cta2 IS NULL THEN
        RAISE EXCEPTION 'No se encontraron dos cuentas válidas de la misma moneda en Silver/Gold.';
    END IF;

    SELECT id_tipo_transaccion INTO v_tipo_transf
    FROM   silver.bfn_tipo_transaccion WHERE requiere_destino ORDER BY id_tipo_transaccion LIMIT 1;
    SELECT id_tipo_transaccion INTO v_tipo_deposito
    FROM   silver.bfn_tipo_transaccion WHERE NOT requiere_destino AND naturaleza_origen = 'C'
    ORDER  BY id_tipo_transaccion LIMIT 1;

    SELECT coalesce(max(id_transaccion), 0) INTO v_max_id FROM operacional.transaccion;

    INSERT INTO operacional.transaccion
           (id_transaccion, id_cuenta_origen, id_cuenta_destino, codigo_sucursal,
            id_tipo_transaccion, id_moneda, fecha_transaccion, fecha_registro,
            monto, descripcion, numero_referencia, estado)
    VALUES
        -- Transferencia 1: cta1 -> cta2 (2025-12-10)
        (v_max_id + 1, v_cta1, v_cta2, v_suc1, v_tipo_transf, v_id_moneda,
         '2025-12-10 09:00:00', TIMESTAMP '2025-12-10 09:00:00',
         15000.00, 'Prueba incremental transferencia 1', 'PRUEBA-INC-001', 'A'),
        -- Transferencia 2: cta2 -> cta1 (2025-12-11)
        (v_max_id + 2, v_cta2, v_cta1, v_suc2, v_tipo_transf, v_id_moneda,
         '2025-12-11 11:30:00', TIMESTAMP '2025-12-11 11:30:00',
         5000.00,  'Prueba incremental transferencia 2', 'PRUEBA-INC-002', 'A'),
        -- Depósito: cta1 (2025-12-12)
        (v_max_id + 3, v_cta1, NULL,   v_suc1, v_tipo_deposito, v_id_moneda,
         '2025-12-12 14:15:00', TIMESTAMP '2025-12-12 14:15:00',
         25000.00, 'Prueba incremental depósito',        'PRUEBA-INC-003', 'A');
END;
$$;

-- 4) Ejecutar el flujo incremental completo
CALL etl.load_all();

-- 5) Verificar deltas en Bronze, Silver y Gold (esperado: +3 / +3 / +5 / +0)
WITH despues AS (
    SELECT (SELECT count(*) FROM bronze.bfn_transaccion) AS bronze_tx,
           (SELECT count(*) FROM silver.bfn_transaccion) AS silver_tx,
           (SELECT count(*) FROM gold.fact_transaccion)  AS fact_tx,
           (SELECT count(*) FROM gold.fact_saldo_cuenta) AS fact_saldo
),
checks (orden, verificacion, esperado, obtenido) AS (
    SELECT 1, 'bronze.bfn_transaccion (delta)', 3, d.bronze_tx - a.bronze_tx FROM tmp_inc_antes AS a CROSS JOIN despues AS d
    UNION ALL
    SELECT 2, 'silver.bfn_transaccion (delta)', 3, d.silver_tx - a.silver_tx FROM tmp_inc_antes AS a CROSS JOIN despues AS d
    UNION ALL
    SELECT 3, 'gold.fact_transaccion (delta)',  5, d.fact_tx   - a.fact_tx   FROM tmp_inc_antes AS a CROSS JOIN despues AS d
    UNION ALL
    SELECT 4, 'gold.fact_saldo_cuenta (delta total filas)', 0, d.fact_saldo - a.fact_saldo FROM tmp_inc_antes AS a CROSS JOIN despues AS d
)
SELECT verificacion,
       esperado,
       obtenido,
       CASE WHEN obtenido = esperado THEN 'OK' ELSE 'FALLA' END AS resultado
FROM   checks
ORDER  BY orden;

-- 6) Verificar que fact_saldo_cuenta recalculó SOLO esas 2 cuentas desde 202512
WITH lote_nuevo AS (
    SELECT max(dwh_batch_id) AS max_batch
    FROM   gold.fact_saldo_cuenta
),
recalculadas AS (
    SELECT f.cuenta_key, f.anio_mes, f.dwh_batch_id
    FROM   gold.fact_saldo_cuenta AS f
    JOIN   lote_nuevo             AS l ON l.max_batch = f.dwh_batch_id
    CROSS  JOIN tmp_inc_antes     AS a
    WHERE  f.dwh_batch_id > a.batch_saldo_antes
),
checks (orden, verificacion, esperado, obtenido) AS (
    SELECT 1, 'cuentas recalculadas en fact_saldo_cuenta', 2,
           (SELECT count(DISTINCT cuenta_key) FROM recalculadas)
    UNION ALL
    SELECT 2, 'cuentas recalculadas fuera de las 2 cuentas de prueba', 0,
           (SELECT count(DISTINCT r.cuenta_key) FROM recalculadas AS r
            WHERE NOT EXISTS (SELECT 1 FROM tmp_inc_cuentas AS c WHERE c.cuenta_key = r.cuenta_key))
    UNION ALL
    SELECT 3, 'primer mes recalculado (anio_mes)', 202512,
           (SELECT coalesce(min(anio_mes), 0) FROM recalculadas)
    UNION ALL
    SELECT 4, 'filas recalculadas (2 cuentas x meses 202512..202601)', 4,
           (SELECT count(*) FROM recalculadas)
)
SELECT verificacion,
       esperado,
       obtenido,
       CASE WHEN obtenido = esperado THEN 'OK' ELSE 'FALLA' END AS resultado
FROM   checks
ORDER  BY orden;

-- Detalle de las filas recalculadas en fact_saldo_cuenta (lote más alto)
SELECT f.cuenta_key, dc.id_cuenta, f.anio_mes,
       f.saldo_inicial, f.total_creditos, f.total_debitos, f.saldo_final,
       f.cantidad_movimientos, f.dwh_batch_id
FROM   gold.fact_saldo_cuenta AS f
JOIN   gold.dim_cuenta        AS dc ON dc.cuenta_key = f.cuenta_key
WHERE  f.dwh_batch_id = (SELECT max(dwh_batch_id) FROM gold.fact_saldo_cuenta)
ORDER  BY f.cuenta_key, f.anio_mes;

DROP TABLE IF EXISTS tmp_inc_antes;
DROP TABLE IF EXISTS tmp_inc_cuentas;
