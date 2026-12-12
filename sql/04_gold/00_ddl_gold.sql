-- =============================================================================
-- sql/04_gold/00_ddl_gold.sql
-- Objetivo    : DDL del modelo estrella de Gold: 7 dimensiones y 3 hechos.
-- Depende de  : 02_crear_esquemas.sql
-- Nombres     : dim_<entidad> / fact_<entidad>; claves subrogadas <entidad>_key.
-- Columnas    : Todas las tablas terminan en dwh_batch_id (lote que insertó o
--               cambió la fila) + dwh_update_date.
--               Los hechos se identifican por su grano: fact_tipo_cambio por
--               (fecha_key, moneda_key), fact_transaccion por (id_transaccion,
--               tipo_movimiento) y fact_saldo_cuenta por (cuenta_key, anio_mes).
-- Nota        : Re-ejecutable: crea solo las tablas que no existen (si cambia una
--               columna hay que borrar la tabla antes). Van en orden de carga por
--               las llaves foráneas.
-- =============================================================================
CREATE TABLE IF NOT EXISTS gold.dim_fecha (
    fecha_key        integer      NOT NULL,                 -- yyyymmdd
    fecha            date         NOT NULL,
    anio             smallint     NOT NULL,
    trimestre        smallint     NOT NULL,
    mes              smallint     NOT NULL,
    nombre_mes       varchar(15)  NOT NULL,
    dia              smallint     NOT NULL,
    dia_semana       smallint     NOT NULL,                 -- lunes = 1 ... domingo = 7
    nombre_dia       varchar(15)  NOT NULL,
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_fecha PRIMARY KEY (fecha_key),
    CONSTRAINT uq_gold_dim_fecha_fecha UNIQUE (fecha)
);

CREATE TABLE IF NOT EXISTS gold.dim_moneda (
    moneda_key       integer GENERATED ALWAYS AS IDENTITY,
    id_moneda        integer      NOT NULL,
    codigo_iso       char(3)      NOT NULL,
    nombre           varchar(50)  NOT NULL,
    es_base          boolean      NOT NULL,
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_moneda PRIMARY KEY (moneda_key),
    CONSTRAINT uq_gold_dim_moneda_id UNIQUE (id_moneda)
);

CREATE TABLE IF NOT EXISTS gold.dim_sucursal (
    sucursal_key     integer GENERATED ALWAYS AS IDENTITY,
    codigo_sucursal  varchar(10)  NOT NULL,
    id_sucursal      integer,
    nombre           varchar(100) NOT NULL,
    provincia        varchar(50),
    canton           varchar(50),
    estado           varchar(10),
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_sucursal PRIMARY KEY (sucursal_key),
    CONSTRAINT uq_gold_dim_sucursal_codigo UNIQUE (codigo_sucursal)
);

CREATE TABLE IF NOT EXISTS gold.dim_tipo_transaccion (
    tipo_transaccion_key  integer GENERATED ALWAYS AS IDENTITY,
    id_tipo_transaccion   integer      NOT NULL,
    codigo                varchar(20)  NOT NULL,
    nombre                varchar(100) NOT NULL,
    requiere_destino      boolean      NOT NULL,
    naturaleza_origen     char(1)      NOT NULL,
    naturaleza_destino    char(1),
    dwh_batch_id          bigint       NOT NULL,
    dwh_update_date       timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_tipo_transaccion PRIMARY KEY (tipo_transaccion_key),
    CONSTRAINT uq_gold_dim_tipo_transaccion_id UNIQUE (id_tipo_transaccion)
);

CREATE TABLE IF NOT EXISTS gold.dim_cliente (
    cliente_key       integer GENERATED ALWAYS AS IDENTITY,
    id_cliente        integer      NOT NULL,
    identificacion    varchar(30)  NOT NULL,
    nombre            varchar(100) NOT NULL,
    apellido          varchar(100),
    correo            varchar(150),
    telefono          varchar(30),
    fecha_nacimiento  date,
    fecha_registro    timestamp(0),
    estado            char(1),
    dwh_batch_id      bigint       NOT NULL,
    dwh_update_date   timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_cliente PRIMARY KEY (cliente_key),
    CONSTRAINT uq_gold_dim_cliente_id UNIQUE (id_cliente)
);

CREATE TABLE IF NOT EXISTS gold.dim_cuenta (
    cuenta_key       integer GENERATED ALWAYS AS IDENTITY,
    id_cuenta        bigint       NOT NULL,
    numero_cuenta    varchar(30)  NOT NULL,
    cliente_key      integer      NOT NULL,
    sucursal_key     integer      NOT NULL,
    moneda_key       integer      NOT NULL,
    tipo_cuenta      varchar(20),
    fecha_apertura   date,
    estado           char(1),
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_cuenta PRIMARY KEY (cuenta_key),
    CONSTRAINT uq_gold_dim_cuenta_id UNIQUE (id_cuenta),
    CONSTRAINT fk_gold_dim_cuenta_cliente  FOREIGN KEY (cliente_key)  REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT fk_gold_dim_cuenta_sucursal FOREIGN KEY (sucursal_key) REFERENCES gold.dim_sucursal (sucursal_key),
    CONSTRAINT fk_gold_dim_cuenta_moneda   FOREIGN KEY (moneda_key)   REFERENCES gold.dim_moneda (moneda_key)
);

CREATE TABLE IF NOT EXISTS gold.dim_saldo_cuenta (
    saldo_cuenta_key     integer GENERATED ALWAYS AS IDENTITY,
    id_saldo_inicial     bigint        NOT NULL,
    cuenta_key           integer       NOT NULL,
    moneda_key           integer       NOT NULL,
    fecha_saldo_inicial  date          NOT NULL,
    saldo_inicial        numeric(18,2) NOT NULL,
    dwh_batch_id         bigint        NOT NULL,
    dwh_update_date      timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_dim_saldo_cuenta PRIMARY KEY (saldo_cuenta_key),
    CONSTRAINT uq_gold_dim_saldo_cuenta_id UNIQUE (id_saldo_inicial),
    CONSTRAINT fk_gold_dim_saldo_cuenta_cuenta FOREIGN KEY (cuenta_key) REFERENCES gold.dim_cuenta (cuenta_key),
    CONSTRAINT fk_gold_dim_saldo_cuenta_moneda FOREIGN KEY (moneda_key) REFERENCES gold.dim_moneda (moneda_key)
);

CREATE TABLE IF NOT EXISTS gold.fact_tipo_cambio (
    fecha_key        integer       NOT NULL,
    moneda_key       integer       NOT NULL,
    tipo_cambio_crc  numeric(18,6) NOT NULL,
    dwh_batch_id     bigint        NOT NULL,
    dwh_update_date  timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_fact_tipo_cambio PRIMARY KEY (fecha_key, moneda_key),
    CONSTRAINT fk_gold_fact_tipo_cambio_fecha  FOREIGN KEY (fecha_key)  REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT fk_gold_fact_tipo_cambio_moneda FOREIGN KEY (moneda_key) REFERENCES gold.dim_moneda (moneda_key)
);

-- Una transacción genera un movimiento ORIGEN y, si el tipo requiere destino, otro DESTINO.
CREATE TABLE IF NOT EXISTS gold.fact_transaccion (
    transaccion_key       bigint GENERATED ALWAYS AS IDENTITY,
    id_transaccion        bigint        NOT NULL,
    tipo_movimiento       varchar(7)    NOT NULL,
    fecha_key             integer       NOT NULL,
    cuenta_key            integer       NOT NULL,
    cliente_key           integer       NOT NULL,
    sucursal_key          integer       NOT NULL,
    moneda_key            integer       NOT NULL,            -- moneda del movimiento
    tipo_transaccion_key  integer       NOT NULL,
    naturaleza            char(1)       NOT NULL,
    monto_original        numeric(18,2) NOT NULL,
    tipo_cambio           numeric(18,6) NOT NULL,
    monto_crc             numeric(18,2) NOT NULL,
    monto_con_signo       numeric(18,2) NOT NULL,
    numero_referencia     varchar(40)   NOT NULL,
    estado                char(1)       NOT NULL,
    dwh_batch_id          bigint        NOT NULL,
    dwh_update_date       timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_fact_transaccion PRIMARY KEY (transaccion_key),
    CONSTRAINT uq_gold_fact_transaccion_mov UNIQUE (id_transaccion, tipo_movimiento),
    CONSTRAINT ck_gold_fact_transaccion_movimiento CHECK (tipo_movimiento IN ('ORIGEN', 'DESTINO')),
    CONSTRAINT ck_gold_fact_transaccion_naturaleza CHECK (naturaleza IN ('C', 'D')),
    CONSTRAINT fk_gold_fact_transaccion_fecha    FOREIGN KEY (fecha_key)            REFERENCES gold.dim_fecha (fecha_key),
    CONSTRAINT fk_gold_fact_transaccion_cuenta   FOREIGN KEY (cuenta_key)           REFERENCES gold.dim_cuenta (cuenta_key),
    CONSTRAINT fk_gold_fact_transaccion_cliente  FOREIGN KEY (cliente_key)          REFERENCES gold.dim_cliente (cliente_key),
    CONSTRAINT fk_gold_fact_transaccion_sucursal FOREIGN KEY (sucursal_key)         REFERENCES gold.dim_sucursal (sucursal_key),
    CONSTRAINT fk_gold_fact_transaccion_moneda   FOREIGN KEY (moneda_key)           REFERENCES gold.dim_moneda (moneda_key),
    CONSTRAINT fk_gold_fact_transaccion_tipo     FOREIGN KEY (tipo_transaccion_key) REFERENCES gold.dim_tipo_transaccion (tipo_transaccion_key)
);

-- Un registro por cuenta y mes, en la moneda de la cuenta y su equivalente en colones.
CREATE TABLE IF NOT EXISTS gold.fact_saldo_cuenta (
    cuenta_key            integer       NOT NULL,
    anio_mes              integer       NOT NULL,            -- yyyymm
    fecha_key_cierre      integer       NOT NULL,
    moneda_key            integer       NOT NULL,            -- moneda de la cuenta
    saldo_inicial         numeric(18,2) NOT NULL,
    total_creditos        numeric(18,2) NOT NULL,
    total_debitos         numeric(18,2) NOT NULL,
    saldo_final           numeric(18,2) NOT NULL,
    tipo_cambio_cierre    numeric(18,6) NOT NULL,
    saldo_inicial_crc     numeric(18,2) NOT NULL,
    total_creditos_crc    numeric(18,2) NOT NULL,
    total_debitos_crc     numeric(18,2) NOT NULL,
    saldo_final_crc       numeric(18,2) NOT NULL,
    cantidad_movimientos  integer       NOT NULL,
    dwh_batch_id          bigint        NOT NULL,
    dwh_update_date       timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_gold_fact_saldo_cuenta PRIMARY KEY (cuenta_key, anio_mes),
    CONSTRAINT fk_gold_fact_saldo_cuenta_cuenta FOREIGN KEY (cuenta_key)       REFERENCES gold.dim_cuenta (cuenta_key),
    CONSTRAINT fk_gold_fact_saldo_cuenta_moneda FOREIGN KEY (moneda_key)       REFERENCES gold.dim_moneda (moneda_key),
    CONSTRAINT fk_gold_fact_saldo_cuenta_fecha  FOREIGN KEY (fecha_key_cierre) REFERENCES gold.dim_fecha (fecha_key)
);

-- Verificación (esperado: 10 tablas)
SELECT table_name FROM information_schema.tables WHERE table_schema = 'gold' ORDER BY table_name;
