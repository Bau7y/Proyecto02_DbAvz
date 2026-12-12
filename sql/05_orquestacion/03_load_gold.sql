-- =============================================================================
-- sql/05_orquestacion/03_load_gold.sql
-- Objetivo    : Orquestador de la capa Gold.
-- Depende de  : todos los procedimientos de sql/04_gold
-- Nota        : Todo corre en la transacción del CALL: si un paso falla se
--               revierte la capa completa (cargas y marcas de agua).
--               El orden es obligatorio por las llaves foráneas: primero las
--               dimensiones (catálogos, clientes, cuentas, saldos) y luego los
--               hechos (tipo de cambio, transacciones y saldos mensuales).
-- =============================================================================
CREATE OR REPLACE PROCEDURE etl.load_gold()
LANGUAGE plpgsql
AS $$
BEGIN
    CALL gold.load_dim_fecha();
    CALL gold.load_dim_moneda();
    CALL gold.load_dim_sucursal();
    CALL gold.load_dim_tipo_transaccion();
    CALL gold.load_dim_cliente();
    CALL gold.load_dim_cuenta();
    CALL gold.load_dim_saldo_cuenta();
    CALL gold.load_fact_tipo_cambio();
    CALL gold.load_fact_transaccion();
    CALL gold.load_fact_saldo_cuenta();
END;
$$;

/* Uso (después de CALL etl.load_silver();):
   CALL etl.load_gold();   -- 1ª vez: 1096/4/10/5/198/296/296 y 1188/5918/3848
   CALL etl.load_gold();   -- 2ª vez: sin cambios
*/
