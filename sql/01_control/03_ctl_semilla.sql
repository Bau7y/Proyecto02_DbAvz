-- =============================================================================
-- sql/01_control/03_ctl_semilla.sql
-- Objetivo    : Sembrar las marcas de agua (en 0) y los parámetros.
-- Depende de  : 01_ctl_tablas.sql
-- Nota        : Solo inserta lo que falta; nunca reinicia una marca existente,
--               así re-ejecutar el script no pierde el avance de las cargas.
--               Las cargas Bronze por hash (catálogos y archivos) no usan marca.
--               Nombre del proceso = '<esquema>.<tabla destino>'.
-- =============================================================================
INSERT INTO ctl.control_carga (proceso, tabla_origen, columna_marca)
VALUES
    -- Bronze: por id_transaccion de la fuente
    ('bronze.bfn_transaccion',          'operacional.transaccion',         'id_transaccion'),
    -- Silver: por dwh_bronze_id
    ('silver.bfn_moneda',               'bronze.bfn_moneda',               'dwh_bronze_id'),
    ('silver.bfn_tipo_transaccion',     'bronze.bfn_tipo_transaccion',     'dwh_bronze_id'),
    ('silver.xlsx_sucursales',          'bronze.xlsx_sucursales',          'dwh_bronze_id'),
    ('silver.csv_tipo_cambio',          'bronze.csv_tipo_cambio',          'dwh_bronze_id'),
    ('silver.bfn_cliente',              'bronze.bfn_cliente',              'dwh_bronze_id'),
    ('silver.bfn_cuenta',               'bronze.bfn_cuenta',               'dwh_bronze_id'),
    ('silver.bfn_saldo_inicial_cuenta', 'bronze.bfn_saldo_inicial_cuenta', 'dwh_bronze_id'),
    ('silver.bfn_transaccion',          'bronze.bfn_transaccion',          'dwh_bronze_id'),
    -- Gold: dimensiones y fact_tipo_cambio por dwh_batch_id de Silver;
    --       fact_transaccion por dwh_silver_id; fact_saldo_cuenta por transaccion_key
    ('gold.dim_moneda',                 'silver.bfn_moneda',               'dwh_batch_id'),
    ('gold.dim_sucursal',               'silver.xlsx_sucursales',          'dwh_batch_id'),
    ('gold.dim_tipo_transaccion',       'silver.bfn_tipo_transaccion',     'dwh_batch_id'),
    ('gold.dim_cliente',                'silver.bfn_cliente',              'dwh_batch_id'),
    ('gold.dim_cuenta',                 'silver.bfn_cuenta',               'dwh_batch_id'),
    ('gold.dim_saldo_cuenta',           'silver.bfn_saldo_inicial_cuenta', 'dwh_batch_id'),
    ('gold.fact_tipo_cambio',           'silver.csv_tipo_cambio',          'dwh_batch_id'),
    ('gold.fact_transaccion',           'silver.bfn_transaccion',          'dwh_silver_id'),
    ('gold.fact_saldo_cuenta',          'gold.fact_transaccion',           'transaccion_key')
ON CONFLICT (proceso) DO NOTHING;

-- ruta_fuentes: carpeta de 02_TipoCambio.csv y 03_Sucursales.csv, SIN barra final.
-- COPY la lee desde el servidor: el servicio de PostgreSQL debe tener permiso de
-- lectura y el usuario debe ser superusuario o tener el rol pg_read_server_files.
-- >>> Cada integrante ajusta la ruta a su máquina con el UPDATE de abajo <<<
INSERT INTO ctl.parametro (nombre, valor, descripcion)
VALUES ('ruta_fuentes', 'C:/dev/Proyecto02_DbAvz/fuentes',
        'Carpeta de 02_TipoCambio.csv y 03_Sucursales.csv (sin barra final, con /)')
ON CONFLICT (nombre) DO NOTHING;

-- Para cambiar la ruta:
-- UPDATE ctl.parametro SET valor = 'C:/mi/ruta/Proyecto02_DbAvz/fuentes' WHERE nombre = 'ruta_fuentes';

-- Verificación (esperado: 18 marcas en 0 y 1 parámetro)
SELECT proceso, tabla_origen, columna_marca, ultimo_valor FROM ctl.control_carga ORDER BY proceso;
SELECT * FROM ctl.parametro;
