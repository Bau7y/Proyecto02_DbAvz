-- =============================================================================
-- sql/03_silver/01_load_silver_bfn_moneda.sql
-- Objetivo    : Limpiar, validar y cargar silver.bfn_moneda desde bronze.bfn_moneda.
-- Depende de  : 00_ddl_silver.sql; bronze.load_bfn_moneda; 03_ctl_semilla.sql
-- Reglas      : V01 id_moneda repetido (queda la versión más reciente) y
--                   codigo_iso repetido (en el lote o ya usado por otra moneda)
--               V04 id_moneda, codigo_iso (3 letras), nombre o es_base vacíos
-- Marca agua  : silver.bfn_moneda = último dwh_bronze_id procesado
-- Esperado    : 4 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Las filas inválidas se descartan sin registrarse (sin auditoría).
--               Upsert: inserta claves nuevas y actualiza solo si algo cambió;
--               dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_bfn_moneda()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.bfn_moneda' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.bfn_moneda en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.bfn_moneda WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Bronze
    END IF;

    INSERT INTO silver.bfn_moneda AS t (id_moneda, codigo_iso, nombre, es_base, dwh_batch_id)
    WITH nuevo AS (
        -- 1) Filas nuevas de Bronze, limpias (trim/upper); V01: la última versión por clave
        SELECT DISTINCT ON (b.id_moneda)
               b.dwh_bronze_id, b.id_moneda,
               upper(btrim(b.codigo_iso)) AS codigo_iso,
               btrim(b.nombre)            AS nombre,
               b.es_base
        FROM   bronze.bfn_moneda AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
        ORDER  BY b.id_moneda, b.dwh_bronze_id DESC
    ),
    valido AS (
        -- 2) V04 obligatorios; V01 código repetido dentro del lote (gana la más reciente)
        SELECT DISTINCT ON (n.codigo_iso) n.*
        FROM   nuevo AS n
        WHERE  n.id_moneda IS NOT NULL
          AND  length(coalesce(n.codigo_iso, '')) = 3
          AND  length(coalesce(n.nombre, '')) > 0
          AND  n.es_base IS NOT NULL
        ORDER  BY n.codigo_iso, n.dwh_bronze_id DESC
    )
    SELECT v.id_moneda, v.codigo_iso, v.nombre, v.es_base, v_batch_id
    FROM   valido AS v
    -- V01 código ya usado por otra moneda en Silver
    WHERE  NOT EXISTS (SELECT 1 FROM silver.bfn_moneda AS s
                       WHERE s.codigo_iso = v.codigo_iso AND s.id_moneda <> v.id_moneda)
    -- 3) Upsert
    ON CONFLICT (id_moneda) DO UPDATE
       SET codigo_iso = excluded.codigo_iso, nombre = excluded.nombre, es_base = excluded.es_base,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.codigo_iso, t.nombre, t.es_base)
           IS DISTINCT FROM (excluded.codigo_iso, excluded.nombre, excluded.es_base);

    -- 4) Marca de agua (misma transacción)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.bfn_moneda';
END;
$$;

/* Prueba rápida (antes: CALL bronze.load_bfn_moneda();):
   CALL silver.load_bfn_moneda();   -- 1ª vez: 4 filas
   CALL silver.load_bfn_moneda();   -- 2ª vez: sin cambios
   SELECT * FROM silver.bfn_moneda ORDER BY id_moneda;
*/
