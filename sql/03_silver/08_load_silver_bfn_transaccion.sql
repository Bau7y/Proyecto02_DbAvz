-- =============================================================================
-- sql/03_silver/08_load_silver_bfn_transaccion.sql
-- Objetivo    : Limpiar, validar y cargar silver.bfn_transaccion desde
--               bronze.bfn_transaccion, convirtiendo la fecha de texto a timestamp.
-- Depende de  : 00_ddl_silver.sql; bronze.load_bfn_transaccion; ctl.fn_try_timestamp;
--               silver.bfn_cuenta, bfn_tipo_transaccion, xlsx_sucursales, bfn_moneda
--               y csv_tipo_cambio ya cargadas
-- Reglas      : (se aplica la primera que falla, en este orden)
--               V01 numero_referencia o id_transaccion repetidos en TODO el historial
--                   de Bronze: solo se conserva la primera aparición
--               V02 monto vacío o <= 0
--               V03 fecha_transaccion vacía o que no convierte (estilos 120 y 103)
--               V04 id_cuenta_origen, id_tipo_transaccion, id_moneda,
--                   numero_referencia o estado vacíos
--               V05 el tipo de transacción no existe en Silver
--               V06 la cuenta origen no existe en Silver
--               V07 el tipo requiere destino y la cuenta destino no existe
--               V08 el tipo requiere destino y origen = destino
--               V09 la sucursal no existe en Silver
--               V10 la moneda no existe en Silver
--               V11 no hay tipo de cambio para (moneda, fecha)
-- Marca agua  : silver.bfn_transaccion = último dwh_bronze_id procesado
-- Esperado    : 4 922 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Las filas descartadas no se registran (sin auditoría).
--               Una transacción no cambia: solo se inserta. dwh_silver_id sigue el
--               orden de llegada (dwh_bronze_id) porque Gold lo usa como marca.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_bfn_transaccion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.bfn_transaccion' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.bfn_transaccion en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.bfn_transaccion WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Bronze
    END IF;

    INSERT INTO silver.bfn_transaccion
           (id_transaccion, id_cuenta_origen, id_cuenta_destino, codigo_sucursal,
            id_tipo_transaccion, id_moneda, fecha_transaccion, fecha_registro, monto,
            descripcion, numero_referencia, estado, dwh_batch_id)
    WITH historial AS (
        -- 1) V01 sobre todo el historial de Bronze (no solo el lote): marca las repetidas
        SELECT h.dwh_bronze_id,
               (h.ref IS NOT NULL
                AND row_number() OVER (PARTITION BY h.ref ORDER BY h.id_transaccion, h.dwh_bronze_id) > 1)
                                                                       AS ref_repetida,
               (h.id_transaccion IS NOT NULL
                AND row_number() OVER (PARTITION BY h.id_transaccion ORDER BY h.dwh_bronze_id) > 1)
                                                                       AS id_repetido
        FROM  (SELECT b.dwh_bronze_id, b.id_transaccion,
                      nullif(btrim(b.numero_referencia), '') AS ref
               FROM   bronze.bfn_transaccion AS b
               WHERE  b.dwh_bronze_id <= v_hasta) AS h
    ),
    lote AS (
        -- 2) Filas nuevas, limpias; la fecha se convierte con ctl.fn_try_timestamp
        SELECT b.dwh_bronze_id, b.id_transaccion, b.id_cuenta_origen, b.id_cuenta_destino,
               nullif(upper(btrim(b.codigo_sucursal)), '')  AS codigo_sucursal,
               b.id_tipo_transaccion, b.id_moneda,
               ctl.fn_try_timestamp(b.fecha_transaccion)    AS fecha_transaccion,
               b.fecha_registro, b.monto,
               nullif(btrim(b.descripcion), '')             AS descripcion,
               nullif(btrim(b.numero_referencia), '')       AS numero_referencia,
               nullif(upper(btrim(b.estado)), '')           AS estado,
               hi.ref_repetida, hi.id_repetido
        FROM   bronze.bfn_transaccion AS b
        JOIN   historial AS hi ON hi.dwh_bronze_id = b.dwh_bronze_id
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
    ),
    evaluada AS (
        -- 3) Primera regla que falla (NULL = la fila es válida)
        SELECT l.*,
               CASE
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
        FROM   lote AS l
        LEFT JOIN silver.bfn_tipo_transaccion AS tt ON tt.id_tipo_transaccion = l.id_tipo_transaccion
        LEFT JOIN silver.bfn_cuenta           AS co ON co.id_cuenta = l.id_cuenta_origen
        LEFT JOIN silver.bfn_cuenta           AS cd ON cd.id_cuenta = l.id_cuenta_destino
        LEFT JOIN silver.xlsx_sucursales      AS su ON su.codigo_sucursal = l.codigo_sucursal
        LEFT JOIN silver.bfn_moneda           AS mo ON mo.id_moneda = l.id_moneda
    )
    SELECT e.id_transaccion, e.id_cuenta_origen, e.id_cuenta_destino, e.codigo_sucursal,
           e.id_tipo_transaccion, e.id_moneda, e.fecha_transaccion, e.fecha_registro, e.monto,
           e.descripcion, e.numero_referencia, e.estado, v_batch_id
    FROM   evaluada AS e
    WHERE  e.regla IS NULL
      -- segunda defensa: lo ya cargado en una corrida anterior
      AND  NOT EXISTS (SELECT 1 FROM silver.bfn_transaccion AS s
                       WHERE s.id_transaccion = e.id_transaccion
                          OR s.numero_referencia = e.numero_referencia)
    ORDER  BY e.dwh_bronze_id;   -- dwh_silver_id sigue el orden de llegada

    -- 4) Marca de agua (misma transacción)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.bfn_transaccion';
END;
$$;

/* Prueba rápida (antes: Bronze y las 7 tablas Silver anteriores cargadas):
   CALL silver.load_bfn_transaccion();   -- 1ª vez: 4 922 filas
   CALL silver.load_bfn_transaccion();   -- 2ª vez: sin cambios
   SELECT count(*) FROM silver.bfn_transaccion;
*/
