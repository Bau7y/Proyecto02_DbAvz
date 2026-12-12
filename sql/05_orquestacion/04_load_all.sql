-- =============================================================================
-- sql/05_orquestacion/04_load_all.sql
-- Objetivo    : Orquestador completo del flujo Medallion (Bronze -> Silver -> Gold).
-- Depende de  : 01_load_bronze.sql, 02_load_silver.sql, 03_load_gold.sql
-- Nota        : Todo corre en la transacción del CALL: si cualquier paso falla
--               se revierte el flujo completo (datos y marcas de agua).
--               Una segunda ejecución sin cambios en la fuente no inserta ni
--               modifica filas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE etl.load_all()
LANGUAGE plpgsql
AS $$
BEGIN
    CALL etl.load_bronze();
    CALL etl.load_silver();
    CALL etl.load_gold();
END;
$$;

/* Uso:
   CALL etl.load_all();   -- 1ª vez: carga completa Bronze -> Silver -> Gold
   CALL etl.load_all();   -- 2ª vez: sin cambios
*/
