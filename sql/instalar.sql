-- =============================================================================
-- sql/instalar.sql
-- Objetivo    : Crear (o actualizar) todos los objetos en orden, de una sola vez.
-- Ejecutar    : 1) psql -U postgres -d postgres      -f sql/00_setup/01_crear_base.sql
--               2) psql -U postgres -d bfn_medallion -f sql/instalar.sql
--               3) Ajustar la ruta de los archivos (ver 03_ctl_semilla.sql):
--                  UPDATE ctl.parametro SET valor = 'C:/.../Proyecto02_DbAvz/fuentes'
--                   WHERE nombre = 'ruta_fuentes';
-- Nota        : \ir incluye archivos con ruta relativa a este script, así que se
--               puede ejecutar desde cualquier carpeta. Todo es re-ejecutable.
--               04_operacional_datos.sql vuelve a llenar la fuente: si ya se
--               hicieron cambios de prueba en operacional, se pierden.
--               Cada archivo nuevo se agrega aquí en su orden.
-- =============================================================================
\set ON_ERROR_STOP on
\set QUIET on

\echo '== 00 setup'
\ir 00_setup/02_crear_esquemas.sql
\ir 00_setup/03_operacional_ddl.sql
\ir 00_setup/04_operacional_datos.sql

\echo '== 01 control'
\ir 01_control/01_ctl_tablas.sql
\ir 01_control/02_ctl_funciones.sql
\ir 01_control/03_ctl_semilla.sql

\echo '== 02 bronze'
\ir 02_bronze/00_ddl_bronze.sql
\ir 02_bronze/01_load_bronze_bfn_moneda.sql
\ir 02_bronze/02_load_bronze_bfn_tipo_transaccion.sql
\ir 02_bronze/03_load_bronze_bfn_cliente.sql
\ir 02_bronze/04_load_bronze_bfn_cuenta.sql
\ir 02_bronze/05_load_bronze_bfn_saldo_inicial_cuenta.sql
\ir 02_bronze/06_load_bronze_bfn_transaccion.sql
\ir 02_bronze/07_load_bronze_csv_tipo_cambio.sql
\ir 02_bronze/08_load_bronze_xlsx_sucursales.sql

\echo '== 03 silver'
\ir 03_silver/00_ddl_silver.sql
\ir 03_silver/01_load_silver_bfn_moneda.sql
\ir 03_silver/02_load_silver_bfn_tipo_transaccion.sql
\ir 03_silver/03_load_silver_xlsx_sucursales.sql
\ir 03_silver/04_load_silver_csv_tipo_cambio.sql
\ir 03_silver/05_load_silver_bfn_cliente.sql
\ir 03_silver/06_load_silver_bfn_cuenta.sql
\ir 03_silver/07_load_silver_bfn_saldo_inicial_cuenta.sql
\ir 03_silver/08_load_silver_bfn_transaccion.sql

\echo '== 04 gold'
\ir 04_gold/00_ddl_gold.sql
\ir 04_gold/01_load_gold_dim_fecha.sql
\ir 04_gold/02_load_gold_dim_moneda.sql
\ir 04_gold/03_load_gold_dim_sucursal.sql
\ir 04_gold/04_load_gold_dim_tipo_transaccion.sql
\ir 04_gold/05_load_gold_dim_cliente.sql
\ir 04_gold/06_load_gold_dim_cuenta.sql
\ir 04_gold/07_load_gold_dim_saldo_cuenta.sql
\ir 04_gold/08_load_gold_fact_tipo_cambio.sql
\ir 04_gold/09_load_gold_fact_transaccion.sql
\ir 04_gold/10_load_gold_fact_saldo_cuenta.sql

\echo '== 05 orquestacion'
\ir 05_orquestacion/01_load_bronze.sql
\ir 05_orquestacion/02_load_silver.sql
\ir 05_orquestacion/03_load_gold.sql
\ir 05_orquestacion/04_load_all.sql

\echo '== instalación terminada'
