-- =============================================================================
-- sql/05_orquestacion/02_load_silver.sql
-- Objetivo    : Orquestador de la capa Silver.
-- Depende de  : todos los procedimientos de sql/03_silver
-- Nota        : Todo corre en la transacción del CALL: si un paso falla se
--               revierte la capa completa (cargas y marcas de agua).
--               El orden es obligatorio por las llaves foráneas: catálogos,
--               luego clientes, cuentas, saldos y al final las transacciones.
-- =============================================================================
CREATE OR REPLACE PROCEDURE etl.load_silver()
LANGUAGE plpgsql
AS $$
BEGIN
    CALL silver.load_bfn_moneda();
    CALL silver.load_bfn_tipo_transaccion();
    CALL silver.load_xlsx_sucursales();
    CALL silver.load_csv_tipo_cambio();
    CALL silver.load_bfn_cliente();
    CALL silver.load_bfn_cuenta();
    CALL silver.load_bfn_saldo_inicial_cuenta();
    CALL silver.load_bfn_transaccion();
END;
$$;

/* Uso (después de CALL etl.load_bronze();):
   CALL etl.load_silver();   -- 1ª vez: 4/5/10/1188/198/296/296/4922
   CALL etl.load_silver();   -- 2ª vez: sin cambios
*/
