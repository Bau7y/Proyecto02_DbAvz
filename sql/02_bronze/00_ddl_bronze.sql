-- =============================================================================
-- sql/02_bronze/00_ddl_bronze.sql
-- Objetivo    : DDL de las 8 tablas Bronze.
-- Depende de  : 02_crear_esquemas.sql
-- Nombres     : <sistema origen>_<tabla origen>  (bfn_ = base operacional,
--               csv_ = archivo 02_TipoCambio.csv, xlsx_ = archivo 03_Sucursales)
-- Columnas    : dwh_bronze_id (identidad, PK) + columnas de la fuente sin
--               transformar + dwh_row_hash + dwh_batch_id + dwh_load_date.
-- Nota        : Bronze es append-only: nunca se actualiza ni se borra. Una
--               versión nueva de una fila = una fila nueva con otro dwh_bronze_id.
--               bfn_transaccion.fecha_transaccion y todo csv_tipo_cambio /
--               xlsx_sucursales son texto crudo: Silver convierte los tipos.
-- =============================================================================
CREATE TABLE IF NOT EXISTS bronze.bfn_moneda (
    dwh_bronze_id  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_moneda      integer,
    codigo_iso     varchar(5),
    nombre         varchar(50),
    es_base        boolean,
    dwh_row_hash   bytea        NOT NULL,
    dwh_batch_id   bigint       NOT NULL,
    dwh_load_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_bfn_moneda_clave
    ON bronze.bfn_moneda (id_moneda, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.bfn_tipo_transaccion (
    dwh_bronze_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_tipo_transaccion  integer,
    codigo               varchar(20),
    nombre               varchar(100),
    requiere_destino     boolean,
    naturaleza_origen    varchar(1),
    naturaleza_destino   varchar(1),
    dwh_row_hash         bytea        NOT NULL,
    dwh_batch_id         bigint       NOT NULL,
    dwh_load_date        timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_bfn_tipo_transaccion_clave
    ON bronze.bfn_tipo_transaccion (id_tipo_transaccion, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.bfn_cliente (
    dwh_bronze_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_cliente        integer,
    identificacion    varchar(30),
    nombre            varchar(100),
    apellido          varchar(100),
    correo            varchar(150),
    telefono          varchar(30),
    fecha_nacimiento  date,
    fecha_registro    timestamp(0),
    estado            varchar(5),
    dwh_row_hash      bytea        NOT NULL,
    dwh_batch_id      bigint       NOT NULL,
    dwh_load_date     timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_bfn_cliente_clave
    ON bronze.bfn_cliente (id_cliente, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.bfn_cuenta (
    dwh_bronze_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_cuenta        bigint,
    numero_cuenta    varchar(30),
    id_cliente       integer,
    codigo_sucursal  varchar(10),
    id_moneda        integer,
    tipo_cuenta      varchar(20),
    fecha_apertura   date,
    estado           varchar(5),
    dwh_row_hash     bytea        NOT NULL,
    dwh_batch_id     bigint       NOT NULL,
    dwh_load_date    timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_bfn_cuenta_clave
    ON bronze.bfn_cuenta (id_cuenta, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.bfn_saldo_inicial_cuenta (
    dwh_bronze_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_saldo_inicial     bigint,
    id_cuenta            bigint,
    fecha_saldo_inicial  date,
    saldo_inicial        numeric(18,2),
    id_moneda            integer,
    dwh_row_hash         bytea        NOT NULL,
    dwh_batch_id         bigint       NOT NULL,
    dwh_load_date        timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_bfn_saldo_inicial_cuenta_clave
    ON bronze.bfn_saldo_inicial_cuenta (id_saldo_inicial, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.bfn_transaccion (
    dwh_bronze_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_transaccion       bigint,
    id_cuenta_origen     bigint,
    id_cuenta_destino    bigint,
    codigo_sucursal      varchar(10),
    id_tipo_transaccion  integer,
    id_moneda            integer,
    fecha_transaccion    varchar(30),
    fecha_registro       timestamp(0),
    monto                numeric(18,2),
    descripcion          varchar(200),
    numero_referencia    varchar(40),
    estado               varchar(5),
    dwh_row_hash         bytea        NOT NULL,
    dwh_batch_id         bigint       NOT NULL,
    dwh_load_date        timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_bfn_transaccion_clave
    ON bronze.bfn_transaccion (id_transaccion, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.csv_tipo_cambio (
    dwh_bronze_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    fecha_tipo_cambio  varchar(30),
    codigo_moneda      varchar(10),
    tipo_cambio_crc    varchar(30),
    fuente             varchar(100),
    referencia         varchar(100),
    archivo_origen     varchar(260),
    dwh_row_hash       bytea        NOT NULL,
    dwh_batch_id       bigint       NOT NULL,
    dwh_load_date      timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_csv_tipo_cambio_clave
    ON bronze.csv_tipo_cambio (fecha_tipo_cambio, codigo_moneda, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

CREATE TABLE IF NOT EXISTS bronze.xlsx_sucursales (
    dwh_bronze_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_sucursal      varchar(30),
    codigo_sucursal  varchar(10),
    nombre           varchar(100),
    provincia        varchar(50),
    canton           varchar(50),
    estado           varchar(5),
    archivo_origen   varchar(260),
    dwh_row_hash     bytea        NOT NULL,
    dwh_batch_id     bigint       NOT NULL,
    dwh_load_date    timestamp(0) NOT NULL DEFAULT localtimestamp(0)
);
CREATE INDEX IF NOT EXISTS ix_bronze_xlsx_sucursales_clave
    ON bronze.xlsx_sucursales (codigo_sucursal, dwh_bronze_id DESC) INCLUDE (dwh_row_hash);

-- Verificación (esperado: 8 tablas)
SELECT table_name FROM information_schema.tables WHERE table_schema = 'bronze' ORDER BY table_name;
