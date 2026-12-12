-- =============================================================================
-- sql/03_silver/00_ddl_silver.sql
-- Objetivo    : DDL de las 8 tablas Silver (contrato de datos para Gold).
-- Depende de  : 02_crear_esquemas.sql
-- Nombres     : mismo nombre que en Bronze (<sistema origen>_<tabla origen>).
--               silver.csv_tipo_cambio guarda el tipo de cambio DIARIO ya
--               completado (equivale a silver.TipoCambioDiario del original).
-- Columnas    : columnas limpias y tipadas + dwh_batch_id (lote que insertó o
--               cambió la fila; Gold lo usa como marca de agua) + dwh_update_date.
--               bfn_transaccion lleva además dwh_silver_id (identidad), que es la
--               marca de agua de gold.fact_transaccion.
-- Nota        : Re-ejecutable: crea solo las tablas que no existen (si cambia una
--               columna hay que borrar la tabla antes). Van en orden de carga por
--               las llaves foráneas. Los textos tienen al menos el largo de Bronze
--               para que Silver nunca falle por truncamiento.
-- =============================================================================
CREATE TABLE IF NOT EXISTS silver.bfn_moneda (
    id_moneda        integer      NOT NULL,
    codigo_iso       char(3)      NOT NULL,
    nombre           varchar(50)  NOT NULL,
    es_base          boolean      NOT NULL,
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_bfn_moneda PRIMARY KEY (id_moneda),
    CONSTRAINT uq_silver_bfn_moneda_codigo_iso UNIQUE (codigo_iso)
);

CREATE TABLE IF NOT EXISTS silver.bfn_tipo_transaccion (
    id_tipo_transaccion  integer      NOT NULL,
    codigo               varchar(20)  NOT NULL,
    nombre               varchar(100) NOT NULL,
    requiere_destino     boolean      NOT NULL,
    naturaleza_origen    char(1)      NOT NULL,
    naturaleza_destino   char(1),
    dwh_batch_id         bigint       NOT NULL,
    dwh_update_date      timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_bfn_tipo_transaccion PRIMARY KEY (id_tipo_transaccion),
    CONSTRAINT uq_silver_bfn_tipo_transaccion_codigo UNIQUE (codigo),
    CONSTRAINT ck_silver_bfn_tipo_transaccion_nat_origen CHECK (naturaleza_origen IN ('C', 'D')),
    CONSTRAINT ck_silver_bfn_tipo_transaccion_nat_destino CHECK
        (NOT requiere_destino OR naturaleza_destino IN ('C', 'D'))
);

CREATE TABLE IF NOT EXISTS silver.xlsx_sucursales (
    codigo_sucursal  varchar(10)  NOT NULL,
    id_sucursal      integer,
    nombre           varchar(100) NOT NULL,
    provincia        varchar(50),
    canton           varchar(50),
    estado           varchar(10),
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_xlsx_sucursales PRIMARY KEY (codigo_sucursal)
);

CREATE TABLE IF NOT EXISTS silver.csv_tipo_cambio (
    fecha_tipo_cambio  date          NOT NULL,
    codigo_moneda      char(3)       NOT NULL,
    tipo_cambio_crc    numeric(18,6) NOT NULL,
    fuente             varchar(100),            -- 'Moneda base' / 'Completada' / fuente real
    referencia         varchar(100),
    dwh_batch_id       bigint        NOT NULL,
    dwh_update_date    timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_csv_tipo_cambio PRIMARY KEY (fecha_tipo_cambio, codigo_moneda),
    CONSTRAINT fk_silver_csv_tipo_cambio_moneda FOREIGN KEY (codigo_moneda)
        REFERENCES silver.bfn_moneda (codigo_iso),
    CONSTRAINT ck_silver_csv_tipo_cambio_tasa CHECK (tipo_cambio_crc > 0)
);

CREATE TABLE IF NOT EXISTS silver.bfn_cliente (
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
    CONSTRAINT pk_silver_bfn_cliente PRIMARY KEY (id_cliente),
    CONSTRAINT uq_silver_bfn_cliente_identificacion UNIQUE (identificacion)
);

CREATE TABLE IF NOT EXISTS silver.bfn_cuenta (
    id_cuenta        bigint       NOT NULL,
    numero_cuenta    varchar(30)  NOT NULL,
    id_cliente       integer      NOT NULL,
    codigo_sucursal  varchar(10)  NOT NULL,
    id_moneda        integer      NOT NULL,
    tipo_cuenta      varchar(20),
    fecha_apertura   date,
    estado           char(1),
    dwh_batch_id     bigint       NOT NULL,
    dwh_update_date  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_bfn_cuenta PRIMARY KEY (id_cuenta),
    CONSTRAINT uq_silver_bfn_cuenta_numero UNIQUE (numero_cuenta),
    CONSTRAINT fk_silver_bfn_cuenta_cliente FOREIGN KEY (id_cliente) REFERENCES silver.bfn_cliente (id_cliente),
    CONSTRAINT fk_silver_bfn_cuenta_sucursal FOREIGN KEY (codigo_sucursal) REFERENCES silver.xlsx_sucursales (codigo_sucursal),
    CONSTRAINT fk_silver_bfn_cuenta_moneda FOREIGN KEY (id_moneda) REFERENCES silver.bfn_moneda (id_moneda)
);

CREATE TABLE IF NOT EXISTS silver.bfn_saldo_inicial_cuenta (
    id_saldo_inicial     bigint        NOT NULL,
    id_cuenta            bigint        NOT NULL,
    fecha_saldo_inicial  date          NOT NULL,
    saldo_inicial        numeric(18,2) NOT NULL,
    id_moneda            integer       NOT NULL,
    dwh_batch_id         bigint        NOT NULL,
    dwh_update_date      timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_bfn_saldo_inicial_cuenta PRIMARY KEY (id_saldo_inicial),
    CONSTRAINT uq_silver_bfn_saldo_inicial_cuenta_fecha UNIQUE (id_cuenta, fecha_saldo_inicial),
    CONSTRAINT fk_silver_bfn_saldo_inicial_cuenta_cuenta FOREIGN KEY (id_cuenta) REFERENCES silver.bfn_cuenta (id_cuenta),
    CONSTRAINT fk_silver_bfn_saldo_inicial_cuenta_moneda FOREIGN KEY (id_moneda) REFERENCES silver.bfn_moneda (id_moneda)
);

-- Sin FK en id_cuenta_destino: V07 solo la exige si el tipo requiere destino.
CREATE TABLE IF NOT EXISTS silver.bfn_transaccion (
    dwh_silver_id        bigint GENERATED ALWAYS AS IDENTITY,   -- marca de agua hacia Gold
    id_transaccion       bigint        NOT NULL,
    id_cuenta_origen     bigint        NOT NULL,
    id_cuenta_destino    bigint,
    codigo_sucursal      varchar(10)   NOT NULL,
    id_tipo_transaccion  integer       NOT NULL,
    id_moneda            integer       NOT NULL,
    fecha_transaccion    timestamp(0)  NOT NULL,                -- ya convertida
    fecha_registro       timestamp(0),
    monto                numeric(18,2) NOT NULL,
    descripcion          varchar(200),
    numero_referencia    varchar(40)   NOT NULL,
    estado               char(1)       NOT NULL,
    dwh_batch_id         bigint        NOT NULL,
    dwh_update_date      timestamp(0)  NOT NULL DEFAULT localtimestamp(0),
    CONSTRAINT pk_silver_bfn_transaccion PRIMARY KEY (dwh_silver_id),
    CONSTRAINT uq_silver_bfn_transaccion_id UNIQUE (id_transaccion),
    CONSTRAINT uq_silver_bfn_transaccion_referencia UNIQUE (numero_referencia),
    CONSTRAINT fk_silver_bfn_transaccion_cuenta FOREIGN KEY (id_cuenta_origen) REFERENCES silver.bfn_cuenta (id_cuenta),
    CONSTRAINT fk_silver_bfn_transaccion_sucursal FOREIGN KEY (codigo_sucursal) REFERENCES silver.xlsx_sucursales (codigo_sucursal),
    CONSTRAINT fk_silver_bfn_transaccion_tipo FOREIGN KEY (id_tipo_transaccion) REFERENCES silver.bfn_tipo_transaccion (id_tipo_transaccion),
    CONSTRAINT fk_silver_bfn_transaccion_moneda FOREIGN KEY (id_moneda) REFERENCES silver.bfn_moneda (id_moneda),
    CONSTRAINT ck_silver_bfn_transaccion_monto CHECK (monto > 0)
);

-- Verificación (esperado: 8 tablas)
SELECT table_name FROM information_schema.tables WHERE table_schema = 'silver' ORDER BY table_name;
