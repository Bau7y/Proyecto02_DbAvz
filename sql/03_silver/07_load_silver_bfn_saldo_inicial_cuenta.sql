-- =============================================================================
-- sql/03_silver/07_load_silver_bfn_saldo_inicial_cuenta.sql
-- Objetivo    : Limpiar, validar y cargar silver.bfn_saldo_inicial_cuenta desde
--               bronze.bfn_saldo_inicial_cuenta.
-- Depende de  : 00_ddl_silver.sql; bronze.load_bfn_saldo_inicial_cuenta;
--               silver.bfn_cuenta y silver.bfn_moneda ya cargadas
-- Reglas      : V01 id_saldo_inicial repetido (queda la versión más reciente) y
--                   (id_cuenta, fecha_saldo_inicial) repetido (en el lote gana el
--                   id_saldo_inicial menor; y no puede estar ya usado por otro id)
--               V02 saldo_inicial vacío
--               V03 fecha_saldo_inicial vacía
--               V06 la cuenta debe existir en Silver
--               V10 la moneda debe existir en Silver
-- Marca agua  : silver.bfn_saldo_inicial_cuenta = último dwh_bronze_id procesado
-- Esperado    : 296 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Las filas inválidas se descartan sin registrarse (sin auditoría).
--               Upsert: dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_bfn_saldo_inicial_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.bfn_saldo_inicial_cuenta' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.bfn_saldo_inicial_cuenta en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta
    FROM   bronze.bfn_saldo_inicial_cuenta WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Bronze
    END IF;

    INSERT INTO silver.bfn_saldo_inicial_cuenta AS t
           (id_saldo_inicial, id_cuenta, fecha_saldo_inicial, saldo_inicial, id_moneda, dwh_batch_id)
    WITH obligatorio AS (
        -- 1) Filas nuevas de Bronze con id, V02 saldo y V03 fecha presentes
        SELECT b.dwh_bronze_id, b.id_saldo_inicial, b.id_cuenta,
               b.fecha_saldo_inicial, b.saldo_inicial, b.id_moneda
        FROM   bronze.bfn_saldo_inicial_cuenta AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
          AND  b.id_saldo_inicial IS NOT NULL
          AND  b.saldo_inicial IS NOT NULL
          AND  b.fecha_saldo_inicial IS NOT NULL
    ),
    version AS (
        -- 2) V01 última versión por id_saldo_inicial
        SELECT DISTINCT ON (o.id_saldo_inicial) o.*
        FROM   obligatorio AS o
        ORDER  BY o.id_saldo_inicial, o.dwh_bronze_id DESC
    ),
    unico AS (
        -- 3) V01 (cuenta, fecha) repetido dentro del lote: gana el id_saldo_inicial menor
        SELECT DISTINCT ON (v.id_cuenta, v.fecha_saldo_inicial) v.*
        FROM   version AS v
        ORDER  BY v.id_cuenta, v.fecha_saldo_inicial, v.id_saldo_inicial
    )
    SELECT u.id_saldo_inicial, u.id_cuenta, u.fecha_saldo_inicial, u.saldo_inicial, u.id_moneda, v_batch_id
    FROM   unico AS u
    -- V01 (cuenta, fecha) ya usado por otro id_saldo_inicial en Silver
    WHERE  NOT EXISTS (SELECT 1 FROM silver.bfn_saldo_inicial_cuenta AS s
                       WHERE s.id_cuenta = u.id_cuenta
                         AND s.fecha_saldo_inicial = u.fecha_saldo_inicial
                         AND s.id_saldo_inicial <> u.id_saldo_inicial)
      -- V06 cuenta, V10 moneda
      AND  EXISTS (SELECT 1 FROM silver.bfn_cuenta AS c WHERE c.id_cuenta = u.id_cuenta)
      AND  EXISTS (SELECT 1 FROM silver.bfn_moneda AS m WHERE m.id_moneda = u.id_moneda)
    -- 4) Upsert
    ON CONFLICT (id_saldo_inicial) DO UPDATE
       SET id_cuenta = excluded.id_cuenta, fecha_saldo_inicial = excluded.fecha_saldo_inicial,
           saldo_inicial = excluded.saldo_inicial, id_moneda = excluded.id_moneda,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.id_cuenta, t.fecha_saldo_inicial, t.saldo_inicial, t.id_moneda)
           IS DISTINCT FROM
           (excluded.id_cuenta, excluded.fecha_saldo_inicial, excluded.saldo_inicial, excluded.id_moneda);

    -- 5) Marca de agua (misma transacción)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.bfn_saldo_inicial_cuenta';
END;
$$;

/* Prueba rápida (antes: Bronze y silver.load_bfn_cuenta() ya cargados):
   CALL silver.load_bfn_saldo_inicial_cuenta();   -- 1ª vez: 296 filas
   CALL silver.load_bfn_saldo_inicial_cuenta();   -- 2ª vez: sin cambios
   SELECT count(*) FROM silver.bfn_saldo_inicial_cuenta;
*/
