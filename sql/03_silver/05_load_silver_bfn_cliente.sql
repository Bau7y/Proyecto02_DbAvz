-- =============================================================================
-- sql/03_silver/05_load_silver_bfn_cliente.sql
-- Objetivo    : Limpiar, validar y cargar silver.bfn_cliente desde bronze.bfn_cliente.
-- Depende de  : 00_ddl_silver.sql; bronze.load_bfn_cliente; 03_ctl_semilla.sql
-- Reglas      : V01 id_cliente repetido (queda la versión válida más reciente)
--               V04 id_cliente, identificacion o nombre vacíos
--               V13 identificacion repetida (en el lote gana el id_cliente menor;
--                   y no puede estar ya usada por otro id_cliente en Silver)
-- Marca agua  : silver.bfn_cliente = último dwh_bronze_id procesado
-- Esperado    : 198 filas en la primera corrida (los clientes 5 y 15 no entran);
--               0 cambios en la segunda
-- Nota        : Las filas inválidas se descartan sin registrarse (sin auditoría).
--               Upsert: dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_bfn_cliente()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.bfn_cliente' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.bfn_cliente en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.bfn_cliente WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Bronze
    END IF;

    INSERT INTO silver.bfn_cliente AS t
           (id_cliente, identificacion, nombre, apellido, correo, telefono,
            fecha_nacimiento, fecha_registro, estado, dwh_batch_id)
    WITH limpio AS (
        -- 1) Filas nuevas de Bronze, limpias (trim / upper / lower / nullif)
        SELECT b.dwh_bronze_id, b.id_cliente,
               nullif(btrim(b.identificacion), '')       AS identificacion,
               nullif(btrim(b.nombre), '')               AS nombre,
               nullif(btrim(b.apellido), '')             AS apellido,
               nullif(lower(btrim(b.correo)), '')        AS correo,
               nullif(btrim(b.telefono), '')             AS telefono,
               b.fecha_nacimiento, b.fecha_registro,
               upper(btrim(b.estado))                    AS estado
        FROM   bronze.bfn_cliente AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
    ),
    obligatorio AS (
        -- 2) V04 campos obligatorios
        SELECT l.*
        FROM   limpio AS l
        WHERE  l.id_cliente IS NOT NULL
          AND  l.identificacion IS NOT NULL
          AND  l.nombre IS NOT NULL
    ),
    version AS (
        -- 3) V01 última versión válida por id_cliente
        SELECT DISTINCT ON (o.id_cliente) o.*
        FROM   obligatorio AS o
        ORDER  BY o.id_cliente, o.dwh_bronze_id DESC
    ),
    unico AS (
        -- 4) V13 dentro del lote: gana el id_cliente menor
        SELECT DISTINCT ON (v.identificacion) v.*
        FROM   version AS v
        ORDER  BY v.identificacion, v.id_cliente
    )
    SELECT u.id_cliente, u.identificacion, u.nombre, u.apellido, u.correo, u.telefono,
           u.fecha_nacimiento, u.fecha_registro, u.estado, v_batch_id
    FROM   unico AS u
    -- V13 contra lo ya cargado: la identificación no puede ser de otro cliente
    WHERE  NOT EXISTS (SELECT 1 FROM silver.bfn_cliente AS s
                       WHERE s.identificacion = u.identificacion AND s.id_cliente <> u.id_cliente)
    -- 5) Upsert
    ON CONFLICT (id_cliente) DO UPDATE
       SET identificacion = excluded.identificacion, nombre = excluded.nombre,
           apellido = excluded.apellido, correo = excluded.correo, telefono = excluded.telefono,
           fecha_nacimiento = excluded.fecha_nacimiento, fecha_registro = excluded.fecha_registro,
           estado = excluded.estado,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.identificacion, t.nombre, t.apellido, t.correo, t.telefono,
            t.fecha_nacimiento, t.fecha_registro, t.estado)
           IS DISTINCT FROM
           (excluded.identificacion, excluded.nombre, excluded.apellido, excluded.correo, excluded.telefono,
            excluded.fecha_nacimiento, excluded.fecha_registro, excluded.estado);

    -- 6) Marca de agua (misma transacción)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.bfn_cliente';
END;
$$;

/* Prueba rápida (antes: CALL bronze.load_bfn_cliente();):
   CALL silver.load_bfn_cliente();   -- 1ª vez: 198 filas
   CALL silver.load_bfn_cliente();   -- 2ª vez: sin cambios
   SELECT count(*) FROM silver.bfn_cliente;
*/
