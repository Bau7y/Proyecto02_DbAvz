-- =============================================================================
-- sql/01_control/02_ctl_funciones.sql
-- Objetivo    : Funciones de apoyo usadas por Bronze y Silver.
-- Depende de  : 01_ctl_tablas.sql
-- Funciones   : ctl.fn_row_hash(VARIADIC text[])  -> bytea   SHA-256 de la fila
--               ctl.fn_try_int(text)               -> integer (NULL si no convierte)
--               ctl.fn_try_numeric(text)           -> numeric (NULL si no convierte)
--               ctl.fn_try_date_iso(text)          -> date    'yyyy-mm-dd'
--               ctl.fn_try_timestamp(text)         -> timestamp(0)
-- Nota        : Equivalen a HASHBYTES('SHA2_256', CONCAT_WS(...)) y TRY_CONVERT
--               de SQL Server. Nunca lanzan error: devuelven NULL y la regla de
--               validación correspondiente (V02/V03) descarta la fila.
--               fn_try_timestamp acepta solo los estilos 120 ('yyyy-mm-dd hh:mi:ss')
--               y 103 ('dd/mm/yyyy hh:mi:ss'), igual que el proyecto original;
--               '12-30-2025' (mm-dd-yyyy) devuelve NULL a propósito (V03).
-- =============================================================================

-- Hash de fila: los NULL se marcan como '~NULL~' para distinguirlos de ''.
CREATE OR REPLACE FUNCTION ctl.fn_row_hash(VARIADIC p_valores text[])
RETURNS bytea
LANGUAGE sql IMMUTABLE
AS $$
    SELECT sha256(convert_to(
               string_agg(coalesce(v, '~NULL~'), '|' ORDER BY i), 'UTF8'))
    FROM   unnest(p_valores) WITH ORDINALITY AS t(v, i);
$$;

CREATE OR REPLACE FUNCTION ctl.fn_try_int(p_texto text)
RETURNS integer
LANGUAGE sql IMMUTABLE
AS $$
    -- Acepta '7' y también '7.0' (así llegan los enteros exportados de Excel)
    SELECT CASE WHEN btrim(p_texto) ~ '^-?[0-9]{1,9}(\.0+)?$'
                THEN btrim(p_texto)::numeric::integer END;
$$;

CREATE OR REPLACE FUNCTION ctl.fn_try_numeric(p_texto text)
RETURNS numeric
LANGUAGE sql IMMUTABLE
AS $$
    SELECT CASE WHEN btrim(p_texto) ~ '^-?[0-9]+(\.[0-9]+)?$'
                THEN btrim(p_texto)::numeric END;
$$;

CREATE OR REPLACE FUNCTION ctl.fn_try_date_iso(p_texto text)
RETURNS date
LANGUAGE plpgsql IMMUTABLE
AS $$
BEGIN
    IF btrim(p_texto) !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN
        RETURN NULL;
    END IF;
    RETURN to_date(btrim(p_texto), 'YYYY-MM-DD');
EXCEPTION WHEN others THEN
    RETURN NULL;   -- fecha imposible, p. ej. 2025-02-30
END;
$$;

CREATE OR REPLACE FUNCTION ctl.fn_try_timestamp(p_texto text)
RETURNS timestamp(0)
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    v text := btrim(p_texto);
BEGIN
    -- Estilo 120: yyyy-mm-dd [hh:mi[:ss]]
    IF v ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}( [0-9]{2}:[0-9]{2}(:[0-9]{2})?)?$' THEN
        RETURN to_timestamp(v, 'YYYY-MM-DD HH24:MI:SS')::timestamp(0);
    END IF;
    -- Estilo 103: dd/mm/yyyy [hh:mi[:ss]]
    IF v ~ '^[0-9]{2}/[0-9]{2}/[0-9]{4}( [0-9]{2}:[0-9]{2}(:[0-9]{2})?)?$' THEN
        RETURN to_timestamp(v, 'DD/MM/YYYY HH24:MI:SS')::timestamp(0);
    END IF;
    RETURN NULL;
EXCEPTION WHEN others THEN
    RETURN NULL;   -- fecha u hora imposible
END;
$$;

-- Verificación rápida (esperado: 2025-12-31 18:45:00 | NULL | 2025-01-02 | NULL | 7 | 504.37)
SELECT ctl.fn_try_timestamp('31/12/2025 18:45:00') AS estilo_103,
       ctl.fn_try_timestamp('12-30-2025')          AS no_convierte,
       ctl.fn_try_date_iso('2025-01-02')           AS fecha_iso,
       ctl.fn_try_date_iso('2025-02-30')           AS fecha_imposible,
       ctl.fn_try_int('7.0')                       AS entero,
       ctl.fn_try_numeric(' 504.37 ')              AS numero;
