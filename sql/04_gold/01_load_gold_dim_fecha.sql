-- =============================================================================
-- sql/04_gold/01_load_gold_dim_fecha.sql
-- Objetivo    : Generar el calendario de gold.dim_fecha (un registro por día).
-- Depende de  : 00_ddl_gold.sql
-- Marca agua  : — (inserta solo los días que faltan en el rango pedido)
-- Esperado    : 1 096 filas (2024-01-01 a 2026-12-31) en la primera corrida;
--               0 cambios en la segunda
-- Nota        : Los nombres de mes y día salen de arreglos fijos en español: no
--               dependen del idioma del servidor. dia_semana usa isodow
--               (lunes = 1 ... domingo = 7), como SET LANGUAGE Spanish del original.
--               Un día ya existente nunca se modifica.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_fecha(
    p_inicio date DEFAULT DATE '2024-01-01',
    p_fin    date DEFAULT DATE '2026-12-31')
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
BEGIN
    IF p_inicio IS NULL OR p_fin IS NULL OR p_fin < p_inicio THEN
        RAISE EXCEPTION 'Rango de fechas inválido: % a % (la fecha final no puede ser menor que la inicial).',
                        p_inicio, p_fin;
    END IF;

    INSERT INTO gold.dim_fecha
           (fecha_key, fecha, anio, trimestre, mes, nombre_mes, dia, dia_semana, nombre_dia, dwh_batch_id)
    SELECT to_char(d.fecha, 'YYYYMMDD')::integer,
           d.fecha,
           extract(year    FROM d.fecha)::smallint,
           extract(quarter FROM d.fecha)::smallint,
           extract(month   FROM d.fecha)::smallint,
           (ARRAY['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto',
                  'septiembre', 'octubre', 'noviembre', 'diciembre'])[extract(month FROM d.fecha)::int],
           extract(day     FROM d.fecha)::smallint,
           extract(isodow  FROM d.fecha)::smallint,
           (ARRAY['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado',
                  'domingo'])[extract(isodow FROM d.fecha)::int],
           v_batch_id
    FROM   generate_series(p_inicio::timestamp, p_fin::timestamp, interval '1 day') AS g(ts)
    CROSS  JOIN LATERAL (SELECT g.ts::date AS fecha) AS d
    ON CONFLICT (fecha_key) DO NOTHING;
END;
$$;

/* Prueba rápida:
   CALL gold.load_dim_fecha();   -- 1ª vez: 1 096 filas
   CALL gold.load_dim_fecha();   -- 2ª vez: sin cambios
   SELECT count(*), min(fecha), max(fecha) FROM gold.dim_fecha;
   SELECT * FROM gold.dim_fecha WHERE fecha = DATE '2025-12-10';   -- miércoles, dia_semana = 3
*/
