-- =============================================================================
-- sql/03_silver/02_load_silver_bfn_tipo_transaccion.sql
-- Objetivo    : Limpiar, validar y cargar silver.bfn_tipo_transaccion.
-- Depende de  : 00_ddl_silver.sql; bronze.load_bfn_tipo_transaccion; 03_ctl_semilla.sql
-- Reglas      : V01 id repetido (última versión) y codigo repetido (en el lote o
--                   ya usado por otro tipo)
--               V04 id, codigo, nombre o requiere_destino vacíos
--               V12 naturaleza_origen distinta de C/D, o tipo que requiere destino
--                   sin naturaleza_destino C/D
-- Marca agua  : silver.bfn_tipo_transaccion = último dwh_bronze_id procesado
-- Esperado    : 5 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Si el tipo no requiere destino, naturaleza_destino se guarda NULL.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_bfn_tipo_transaccion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.bfn_tipo_transaccion' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.bfn_tipo_transaccion en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.bfn_tipo_transaccion WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;
    END IF;

    INSERT INTO silver.bfn_tipo_transaccion AS t
           (id_tipo_transaccion, codigo, nombre, requiere_destino, naturaleza_origen, naturaleza_destino, dwh_batch_id)
    WITH nuevo AS (
        -- 1) Filas nuevas de Bronze, limpias; V01: la última versión por clave
        SELECT DISTINCT ON (b.id_tipo_transaccion)
               b.dwh_bronze_id, b.id_tipo_transaccion,
               upper(btrim(b.codigo))             AS codigo,
               btrim(b.nombre)                    AS nombre,
               b.requiere_destino,
               upper(btrim(b.naturaleza_origen))  AS naturaleza_origen,
               upper(btrim(b.naturaleza_destino)) AS naturaleza_destino
        FROM   bronze.bfn_tipo_transaccion AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
        ORDER  BY b.id_tipo_transaccion, b.dwh_bronze_id DESC
    ),
    valido AS (
        -- 2) V04 obligatorios; V12 naturalezas; V01 código repetido dentro del lote
        SELECT DISTINCT ON (n.codigo) n.*
        FROM   nuevo AS n
        WHERE  n.id_tipo_transaccion IS NOT NULL
          AND  length(coalesce(n.codigo, '')) > 0
          AND  length(coalesce(n.nombre, '')) > 0
          AND  n.requiere_destino IS NOT NULL
          AND  n.naturaleza_origen IN ('C', 'D')
          AND  (NOT n.requiere_destino OR n.naturaleza_destino IN ('C', 'D'))
        ORDER  BY n.codigo, n.dwh_bronze_id DESC
    )
    SELECT v.id_tipo_transaccion, v.codigo, v.nombre, v.requiere_destino, v.naturaleza_origen,
           CASE WHEN v.requiere_destino THEN v.naturaleza_destino END,
           v_batch_id
    FROM   valido AS v
    -- V01 código ya usado por otro tipo en Silver
    WHERE  NOT EXISTS (SELECT 1 FROM silver.bfn_tipo_transaccion AS s
                       WHERE s.codigo = v.codigo AND s.id_tipo_transaccion <> v.id_tipo_transaccion)
    -- 3) Upsert
    ON CONFLICT (id_tipo_transaccion) DO UPDATE
       SET codigo = excluded.codigo, nombre = excluded.nombre, requiere_destino = excluded.requiere_destino,
           naturaleza_origen = excluded.naturaleza_origen, naturaleza_destino = excluded.naturaleza_destino,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.codigo, t.nombre, t.requiere_destino, t.naturaleza_origen, t.naturaleza_destino)
           IS DISTINCT FROM
           (excluded.codigo, excluded.nombre, excluded.requiere_destino, excluded.naturaleza_origen, excluded.naturaleza_destino);

    -- 4) Marca de agua
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.bfn_tipo_transaccion';
END;
$$;

/* Prueba rápida (antes: CALL bronze.load_bfn_tipo_transaccion();):
   CALL silver.load_bfn_tipo_transaccion();   -- 1ª vez: 5 filas
   CALL silver.load_bfn_tipo_transaccion();   -- 2ª vez: sin cambios
   SELECT * FROM silver.bfn_tipo_transaccion ORDER BY id_tipo_transaccion;
*/
