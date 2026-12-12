-- =============================================================================
-- sql/06_pruebas/01_perfilado.sql
-- Objetivo    : Perfilado de calidad del esquema operacional (fuente) antes de
--               ejecutar la carga Medallion.
-- Depende de  : sql/instalar.sql (esquema operacional y ctl.fn_try_timestamp)
-- Nota        : Solo lectura. No modifica datos ni requiere haber corrido el ETL.
-- =============================================================================

-- 1) Conteos generales de las 6 tablas fuente
SELECT 'operacional.cliente'              AS tabla, count(*) AS filas FROM operacional.cliente
UNION ALL
SELECT 'operacional.moneda',              count(*) FROM operacional.moneda
UNION ALL
SELECT 'operacional.tipo_transaccion',    count(*) FROM operacional.tipo_transaccion
UNION ALL
SELECT 'operacional.cuenta',              count(*) FROM operacional.cuenta
UNION ALL
SELECT 'operacional.saldo_inicial_cuenta',count(*) FROM operacional.saldo_inicial_cuenta
UNION ALL
SELECT 'operacional.transaccion',         count(*) FROM operacional.transaccion;

-- 2) Rango de fechas en operacional.transaccion (esperado: 2025-01-02 ... 2027-04-15)
SELECT min(ctl.fn_try_timestamp(fecha_transaccion)::date) AS fecha_min,
       max(ctl.fn_try_timestamp(fecha_transaccion)::date) AS fecha_max,
       count(*) FILTER (WHERE fecha_transaccion IS NOT NULL
                          AND fecha_transaccion !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$')
                                                          AS fechas_no_estilo_120,
       count(*) FILTER (WHERE fecha_transaccion IS NULL)  AS fechas_nulas,
       count(*) FILTER (WHERE fecha_transaccion IS NOT NULL
                          AND ctl.fn_try_timestamp(fecha_transaccion) IS NULL)
                                                          AS fechas_no_convertibles
FROM   operacional.transaccion;

-- Detalle de fechas que no cumplen estilo 120 (esperado: 2 filas no nulas)
SELECT id_registro_origen, id_transaccion, fecha_transaccion,
       ctl.fn_try_timestamp(fecha_transaccion) AS fecha_convertida
FROM   operacional.transaccion
WHERE  fecha_transaccion IS NULL
   OR  fecha_transaccion !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$'
ORDER  BY id_registro_origen;

-- 3) Distribución de estados en transacciones (esperado: A = 4 956, P = 44)
SELECT estado, count(*) AS filas
FROM   operacional.transaccion
GROUP  BY estado
ORDER  BY estado;

-- 4) Resumen de hallazgos de calidad en operacional.transaccion
SELECT 'id_transaccion nulo'                    AS hallazgo,
       count(*)                                 AS filas
FROM   operacional.transaccion
WHERE  id_transaccion IS NULL
UNION ALL
SELECT 'id_transaccion repetido (extras)',
       coalesce(sum(cnt - 1), 0)
FROM  (SELECT id_transaccion, count(*) AS cnt
       FROM   operacional.transaccion
       WHERE  id_transaccion IS NOT NULL
       GROUP  BY id_transaccion
       HAVING count(*) > 1) AS dup
UNION ALL
SELECT 'numero_referencia repetido (extras)',
       coalesce(sum(cnt - 1), 0)
FROM  (SELECT btrim(numero_referencia) AS ref_limpia, count(*) AS cnt
       FROM   operacional.transaccion
       WHERE  nullif(btrim(numero_referencia), '') IS NOT NULL
       GROUP  BY btrim(numero_referencia)
       HAVING count(*) > 1) AS dup
UNION ALL
SELECT 'monto nulo o <= 0',
       count(*)
FROM   operacional.transaccion
WHERE  monto IS NULL OR monto <= 0
UNION ALL
SELECT 'sucursal XX-999',
       count(*)
FROM   operacional.transaccion
WHERE  upper(btrim(codigo_sucursal)) = 'XX-999'
UNION ALL
SELECT 'sin codigo_sucursal',
       count(*)
FROM   operacional.transaccion
WHERE  nullif(btrim(codigo_sucursal), '') IS NULL
UNION ALL
SELECT 'cuenta origen inexistente en operacional.cuenta',
       count(*)
FROM   operacional.transaccion AS t
WHERE  t.id_cuenta_origen IS NOT NULL
  AND  NOT EXISTS (SELECT 1 FROM operacional.cuenta AS c WHERE c.id_cuenta = t.id_cuenta_origen)
UNION ALL
SELECT 'transferencia sin cuenta destino válida',
       count(*)
FROM   operacional.transaccion      AS t
JOIN   operacional.tipo_transaccion AS tt ON tt.id_tipo_transaccion = t.id_tipo_transaccion
WHERE  tt.requiere_destino
  AND  (t.id_cuenta_destino IS NULL
        OR NOT EXISTS (SELECT 1 FROM operacional.cuenta AS c WHERE c.id_cuenta = t.id_cuenta_destino))
UNION ALL
SELECT 'transferencia con cuenta origen = destino',
       count(*)
FROM   operacional.transaccion      AS t
JOIN   operacional.tipo_transaccion AS tt ON tt.id_tipo_transaccion = t.id_tipo_transaccion
WHERE  tt.requiere_destino
  AND  t.id_cuenta_origen = t.id_cuenta_destino
UNION ALL
SELECT 'moneda distinta a la de la cuenta origen',
       count(*)
FROM   operacional.transaccion AS t
JOIN   operacional.cuenta      AS c ON c.id_cuenta = t.id_cuenta_origen
WHERE  t.id_moneda IS DISTINCT FROM c.id_moneda;

-- 5) Hallazgos en clientes (identificación vacía o repetida) y sus cuentas
SELECT 'cliente sin identificacion o nombre' AS hallazgo,
       count(*)                              AS filas
FROM   operacional.cliente
WHERE  nullif(btrim(identificacion), '') IS NULL
   OR  nullif(btrim(nombre), '')         IS NULL
UNION ALL
SELECT 'cliente con identificacion repetida (extras)',
       coalesce(sum(cnt - 1), 0)
FROM  (SELECT btrim(identificacion) AS id_limpia, count(*) AS cnt
       FROM   operacional.cliente
       WHERE  nullif(btrim(identificacion), '') IS NOT NULL
       GROUP  BY btrim(identificacion)
       HAVING count(*) > 1) AS dup;
