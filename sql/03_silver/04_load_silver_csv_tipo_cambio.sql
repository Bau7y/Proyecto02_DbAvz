-- =============================================================================
-- sql/03_silver/04_load_silver_csv_tipo_cambio.sql
-- Objetivo    : Validar el tipo de cambio de Bronze y completar el calendario
--               diario en silver.csv_tipo_cambio (TipoCambioDiario del original).
-- Depende de  : 00_ddl_silver.sql; silver.load_bfn_moneda (corre antes);
--               bronze.load_csv_tipo_cambio; 03_ctl_semilla.sql
-- Reglas      : V01 (fecha + moneda) repetida: queda la versión más reciente
--               V03 fecha nula o no convertible ('yyyy-mm-dd')
--               V15 fecha fuera del calendario de gold.dim_fecha (2024-01-01 … 2026-12-31)
--               V02 tasa nula, no numérica o <= 0
--               V10 moneda inexistente en silver.bfn_moneda (o es la moneda base)
-- Completado  : rango = 1 de enero del primer año con tasa real -> fin del mes de
--               la última tasa real. Moneda base (CRC): tasa 1 todos los días
--               (fuente 'Moneda base'). Demás monedas con al menos una tasa real:
--               la real si existe; si no, la del día anterior más cercano y, si no
--               hay anterior, la siguiente (fuente 'Completada').
-- Marca agua  : silver.csv_tipo_cambio = último dwh_bronze_id procesado
-- Esperado    : 1 188 filas = 396 días (2025-01-01 … 2026-01-31) x 3 monedas
--               (730 reales + 396 base + 62 completadas); 0 cambios en la 2ª corrida
-- Nota        : Las tasas reales ya guardadas se reutilizan para completar, así
--               una tasa nueva que llegue después corrige los días completados.
-- =============================================================================
CREATE OR REPLACE PROCEDURE silver.load_csv_tipo_cambio()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id  bigint := nextval('ctl.seq_batch');
    v_desde     bigint;
    v_hasta     bigint;
    v_fecha_min date   := DATE '2024-01-01';   -- calendario de gold.dim_fecha (V15)
    v_fecha_max date   := DATE '2026-12-31';
    v_ini       date;
    v_fin       date;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'silver.csv_tipo_cambio' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua silver.csv_tipo_cambio en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_bronze_id) INTO v_hasta FROM bronze.csv_tipo_cambio WHERE dwh_bronze_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;
    END IF;

    -- 1) Filas nuevas con tipos convertidos; V01 última versión por (fecha, moneda)
    -- 2) Validación: V03, V15, V02, V10
    IF to_regclass('pg_temp.tmp_tc_real') IS NOT NULL THEN
        DROP TABLE tmp_tc_real;
    END IF;
    CREATE TEMP TABLE tmp_tc_real ON COMMIT DROP AS
    WITH crudo AS (
        SELECT b.dwh_bronze_id,
               ctl.fn_try_date_iso(b.fecha_tipo_cambio)         AS fecha,
               upper(btrim(b.codigo_moneda))                    AS moneda,
               ctl.fn_try_numeric(b.tipo_cambio_crc)            AS tasa,
               nullif(btrim(b.fuente), '')                      AS fuente,
               nullif(btrim(b.referencia), '')                  AS referencia
        FROM   bronze.csv_tipo_cambio AS b
        WHERE  b.dwh_bronze_id > v_desde AND b.dwh_bronze_id <= v_hasta
    ),
    ultimo AS (
        SELECT DISTINCT ON (c.fecha, c.moneda) c.*
        FROM   crudo AS c
        ORDER  BY c.fecha, c.moneda, c.dwh_bronze_id DESC
    ),
    valido AS (
        SELECT u.fecha, u.moneda::char(3) AS moneda, u.tasa::numeric(18,6) AS tasa, u.fuente, u.referencia
        FROM   ultimo AS u
        WHERE  u.fecha IS NOT NULL                                  -- V03
          AND  u.fecha BETWEEN v_fecha_min AND v_fecha_max          -- V15
          AND  u.tasa IS NOT NULL AND u.tasa > 0                    -- V02
          AND  EXISTS (SELECT 1 FROM silver.bfn_moneda AS m         -- V10
                       WHERE m.codigo_iso = u.moneda AND NOT m.es_base)
    )
    -- 3) Tasas reales = las nuevas válidas + las reales ya guardadas en Silver
    --    (no completadas ni base) que el lote no reemplaza
    SELECT v.fecha, v.moneda, v.tasa, v.fuente, v.referencia
    FROM   valido AS v
    UNION ALL
    SELECT s.fecha_tipo_cambio, s.codigo_moneda, s.tipo_cambio_crc, s.fuente, s.referencia
    FROM   silver.csv_tipo_cambio AS s
    WHERE  coalesce(s.fuente, '') NOT IN ('Completada', 'Moneda base')
      AND  NOT EXISTS (SELECT 1 FROM valido AS v
                       WHERE v.fecha = s.fecha_tipo_cambio AND v.moneda = s.codigo_moneda);

    CREATE UNIQUE INDEX ON tmp_tc_real (moneda, fecha);

    -- 4) Calendario: 1 de enero del primer año real -> fin de mes de la última tasa real
    SELECT make_date(extract(year FROM min(fecha))::int, 1, 1),
           (date_trunc('month', max(fecha)) + interval '1 month - 1 day')::date
    INTO   v_ini, v_fin
    FROM   tmp_tc_real;

    IF v_ini IS NOT NULL THEN
        INSERT INTO silver.csv_tipo_cambio AS t
               (fecha_tipo_cambio, codigo_moneda, tipo_cambio_crc, fuente, referencia, dwh_batch_id)
        WITH dias AS (
            SELECT d::date AS fecha FROM generate_series(v_ini, v_fin, interval '1 day') AS d
        ),
        final AS (
            -- 4a) Moneda base: tasa 1 todos los días
            SELECT d.fecha, m.codigo_iso AS moneda, 1::numeric(18,6) AS tasa,
                   'Moneda base'::varchar(100) AS fuente, NULL::varchar(100) AS referencia
            FROM   dias AS d CROSS JOIN silver.bfn_moneda AS m
            WHERE  m.es_base
            UNION ALL
            -- 4b) Demás monedas con al menos una tasa real
            SELECT d.fecha, mo.moneda,
                   coalesce(r.tasa, ant.tasa, sig.tasa),
                   CASE WHEN r.tasa IS NOT NULL THEN r.fuente ELSE 'Completada' END,
                   CASE WHEN r.tasa IS NOT NULL THEN r.referencia END
            FROM   dias AS d
            CROSS  JOIN (SELECT DISTINCT moneda FROM tmp_tc_real) AS mo
            LEFT   JOIN tmp_tc_real AS r ON r.moneda = mo.moneda AND r.fecha = d.fecha
            LEFT   JOIN LATERAL (SELECT x.tasa FROM tmp_tc_real AS x
                                 WHERE x.moneda = mo.moneda AND x.fecha < d.fecha
                                 ORDER BY x.fecha DESC LIMIT 1) AS ant ON r.tasa IS NULL
            LEFT   JOIN LATERAL (SELECT x.tasa FROM tmp_tc_real AS x
                                 WHERE x.moneda = mo.moneda AND x.fecha > d.fecha
                                 ORDER BY x.fecha ASC LIMIT 1) AS sig ON r.tasa IS NULL
        )
        SELECT f.fecha, f.moneda, f.tasa, f.fuente, f.referencia, v_batch_id
        FROM   final AS f
        -- 5) Upsert: solo cambia lo que es distinto (dwh_batch_id marca lo tocado)
        ON CONFLICT (fecha_tipo_cambio, codigo_moneda) DO UPDATE
           SET tipo_cambio_crc = excluded.tipo_cambio_crc, fuente = excluded.fuente,
               referencia = excluded.referencia,
               dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
         WHERE (t.tipo_cambio_crc, t.fuente, t.referencia)
               IS DISTINCT FROM (excluded.tipo_cambio_crc, excluded.fuente, excluded.referencia);
    END IF;

    -- 6) Marca de agua
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'silver.csv_tipo_cambio';
END;
$$;

/* Prueba rápida (antes: silver.load_bfn_moneda y bronze.load_csv_tipo_cambio):
   CALL silver.load_csv_tipo_cambio();   -- 1ª vez: 1 188 filas
   CALL silver.load_csv_tipo_cambio();   -- 2ª vez: sin cambios
   SELECT codigo_moneda, count(*) AS filas, min(fecha_tipo_cambio) AS desde, max(fecha_tipo_cambio) AS hasta,
          count(*) FILTER (WHERE fuente = 'Completada') AS completadas
   FROM silver.csv_tipo_cambio GROUP BY codigo_moneda;       -- 3 monedas x 396 días; USD/EUR 31 completadas
   SELECT * FROM silver.csv_tipo_cambio WHERE fecha_tipo_cambio = '2025-01-01';  -- USD/EUR toman la tasa del 2025-01-02
*/
