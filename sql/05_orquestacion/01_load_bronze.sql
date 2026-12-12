-- =============================================================================
-- sql/05_orquestacion/01_load_bronze.sql
-- Objetivo    : Orquestador de la capa Bronze.
-- Depende de  : todos los procedimientos de sql/02_bronze
-- Nota        : Todo corre en la transacción del CALL: si un paso falla se
--               revierte la capa completa (cargas y marca de agua).
--               El orden no importa en Bronze (no hay dependencias entre tablas):
--               primero la base operacional y luego los archivos.
-- =============================================================================
CREATE OR REPLACE PROCEDURE etl.load_bronze()
LANGUAGE plpgsql
AS $$
BEGIN
    CALL bronze.load_bfn_moneda();
    CALL bronze.load_bfn_tipo_transaccion();
    CALL bronze.load_bfn_cliente();
    CALL bronze.load_bfn_cuenta();
    CALL bronze.load_bfn_saldo_inicial_cuenta();
    CALL bronze.load_bfn_transaccion();
    CALL bronze.load_csv_tipo_cambio();
    CALL bronze.load_xlsx_sucursales();
END;
$$;

/* Uso:
   CALL etl.load_bronze();   -- 1ª vez: 4/5/200/300/300/4999/730/10
   CALL etl.load_bronze();   -- 2ª vez: sin filas nuevas
*/
