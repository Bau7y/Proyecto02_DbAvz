-- =============================================================================
-- sql/03_silver/06_load_silver_bfn_cuenta.sql
-- Objetivo    : Limpiar, validar y cargar silver.bfn_cuenta desde bronze.bfn_cuenta.
-- Depende de  : 00_ddl_silver.sql; bronze.load_bfn_cuenta; silver.bfn_cliente,
--               silver.xlsx_sucursales y silver.bfn_moneda ya cargadas
-- Reglas      : V01 id_cuenta repetido (queda la versión más reciente) y
--                   numero_cuenta repetido (en el lote gana el id_cuenta menor;
--                   y no puede estar ya usado por otro id_cuenta en Silver)
--               V04 id_cuenta, numero_cuenta, id_cliente, id_moneda o
--                   codigo_sucursal vacíos
--               V14 el cliente debe existir en Silver
--               V09 la sucursal debe existir en Silver
--               V10 la moneda debe existir en Silver
-- Marca agua  : silver.bfn_cuenta = último dwh_bronze_id procesado
-- Esperado    : 296 filas en la primera corrida (las 4 cuentas de los clientes 5
--               y 15 no entran); 0 cambios en la segunda
-- Nota        : Las filas inválidas se descartan sin registrarse (sin auditoría).
--               Upsert: dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_bfn_cuenta()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.bfn_cuenta' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.bfn_cuenta en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.bfn_cuenta WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Bronze
    END IF;

    INSERT INTO silver.bfn_cuenta AS t
           (id_cuenta, numero_cuenta, id_cliente, codigo_sucursal, id_moneda,
            tipo_cuenta, fecha_apertura, estado, dwh_batch_id)
    WITH limpio AS (
        -- 1) Filas nuevas de Bronze, limpias (trim / upper / nullif)
        SELECT b.dwh_bronze_id, b.id_cuenta,
               nullif(upper(btrim(b.numero_cuenta)), '')   AS numero_cuenta,
               b.id_cliente,
               nullif(upper(btrim(b.codigo_sucursal)), '') AS codigo_sucursal,
               b.id_moneda,
               nullif(upper(btrim(b.tipo_cuenta)), '')     AS tipo_cuenta,
               b.fecha_apertura,
               upper(btrim(b.estado))                      AS estado
        FROM   bronze.bfn_cuenta AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
    ),
    obligatorio AS (
        -- 2) V04 campos obligatorios
        SELECT l.*
        FROM   limpio AS l
        WHERE  l.id_cuenta IS NOT NULL
          AND  l.numero_cuenta IS NOT NULL
          AND  l.id_cliente IS NOT NULL
          AND  l.id_moneda IS NOT NULL
          AND  l.codigo_sucursal IS NOT NULL
    ),
    version AS (
        -- 3) V01 última versión por id_cuenta
        SELECT DISTINCT ON (o.id_cuenta) o.*
        FROM   obligatorio AS o
        ORDER  BY o.id_cuenta, o.dwh_bronze_id DESC
    ),
    unico AS (
        -- 4) V01 numero_cuenta repetido dentro del lote: gana el id_cuenta menor
        SELECT DISTINCT ON (v.numero_cuenta) v.*
        FROM   version AS v
        ORDER  BY v.numero_cuenta, v.id_cuenta
    )
    SELECT u.id_cuenta, u.numero_cuenta, u.id_cliente, u.codigo_sucursal, u.id_moneda,
           u.tipo_cuenta, u.fecha_apertura, u.estado, v_batch_id
    FROM   unico AS u
    -- V01 numero_cuenta ya usado por otro id_cuenta en Silver
    WHERE  NOT EXISTS (SELECT 1 FROM silver.bfn_cuenta AS s
                       WHERE s.numero_cuenta = u.numero_cuenta AND s.id_cuenta <> u.id_cuenta)
      -- V14 cliente, V09 sucursal, V10 moneda
      AND  EXISTS (SELECT 1 FROM silver.bfn_cliente    AS c WHERE c.id_cliente = u.id_cliente)
      AND  EXISTS (SELECT 1 FROM silver.xlsx_sucursales AS x WHERE x.codigo_sucursal = u.codigo_sucursal)
      AND  EXISTS (SELECT 1 FROM silver.bfn_moneda     AS m WHERE m.id_moneda = u.id_moneda)
    -- 5) Upsert
    ON CONFLICT (id_cuenta) DO UPDATE
       SET numero_cuenta = excluded.numero_cuenta, id_cliente = excluded.id_cliente,
           codigo_sucursal = excluded.codigo_sucursal, id_moneda = excluded.id_moneda,
           tipo_cuenta = excluded.tipo_cuenta, fecha_apertura = excluded.fecha_apertura,
           estado = excluded.estado,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.numero_cuenta, t.id_cliente, t.codigo_sucursal, t.id_moneda,
            t.tipo_cuenta, t.fecha_apertura, t.estado)
           IS DISTINCT FROM
           (excluded.numero_cuenta, excluded.id_cliente, excluded.codigo_sucursal, excluded.id_moneda,
            excluded.tipo_cuenta, excluded.fecha_apertura, excluded.estado);

    -- 6) Marca de agua (misma transacción)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.bfn_cuenta';
END;
$$;

/* Prueba rápida (antes: CALL bronze.load_bfn_cuenta(); y silver.load_bfn_cliente()):
   CALL silver.load_bfn_cuenta();   -- 1ª vez: 296 filas
   CALL silver.load_bfn_cuenta();   -- 2ª vez: sin cambios
   SELECT count(*) FROM silver.bfn_cuenta;
*/
