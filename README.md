# Proyecto02_DbAvz · BFN Medallion en PostgreSQL

Solución ETL en **PostgreSQL** para el Banco Financiero Nacional (BFN): SQL puro, **arquitectura Medallion** (Bronze → Silver → Gold), **carga incremental** y **validaciones V01–V15**.

- Sin SSIS: todo son procedimientos `plpgsql` que se ejecutan con `CALL`.
- Sin auditoría: no hay tablas de errores, de filas rechazadas ni contadores de ejecución. Si un paso falla, PostgreSQL revierte la transacción completa (datos y marca de agua) y el error sale en la consola.
- Lo único de control que se guarda son las **marcas de agua** (`ctl.control_carga`), que la carga incremental necesita.

## Requisitos

- PostgreSQL 13 o superior (se usa `GENERATED AS IDENTITY`, `INSERT … ON CONFLICT`, `DISTINCT ON`, `generate_series`). Probado en PostgreSQL 16.
- Un usuario superusuario o con el rol `pg_read_server_files` (los CSV se leen con `COPY` desde el servidor).
- El servicio de PostgreSQL debe poder leer la carpeta `fuentes/`.

## Instalación y ejecución

```bash
# 1) Crear la base (conectado a "postgres")
psql -U postgres -d postgres -f sql/00_setup/01_crear_base.sql

# 2) Crear esquemas, fuente, control, tablas y procedimientos
psql -U postgres -d bfn_medallion -f sql/instalar.sql

# 3) Indicar dónde están los archivos fuente (una vez por máquina, con "/" y sin barra final)
psql -U postgres -d bfn_medallion -c "UPDATE ctl.parametro SET valor = 'C:/dev/Proyecto02_DbAvz/fuentes' WHERE nombre = 'ruta_fuentes';"

# 4) Cargar todo el flujo Medallion (Bronze -> Silver -> Gold)
psql -U postgres -d bfn_medallion -c "CALL etl.load_all();"
```

También se puede ejecutar capa por capa en orden: `CALL etl.load_bronze();`, `CALL etl.load_silver();` y `CALL etl.load_gold();`.

Para repetir la demo desde cero: `sql/00_setup/99_reiniciar.sql` y luego otra vez `sql/instalar.sql`.

## Pruebas

Los scripts en `sql/06_pruebas/` verifican la fuente, la carga inicial, la re-ejecución sin cambios, la carga incremental y el recálculo independiente de saldos (no forman parte de `instalar.sql`):

```bash
# 1) Perfilado de calidad de la fuente operacional (antes o después de cargar)
psql -U postgres -d bfn_medallion -f sql/06_pruebas/01_perfilado.sql

# 2) Conteos de aceptación (Bronze, Silver y Gold) y desglose de reglas V01–V11
psql -U postgres -d bfn_medallion -f sql/06_pruebas/02_aceptacion.sql

# 3) Idempotencia: re-ejecuta CALL etl.load_all() y comprueba 0 cambios y 0 duplicados
psql -U postgres -d bfn_medallion -f sql/06_pruebas/03_reejecucion.sql

# 4) Carga incremental: inserta 3 transacciones nuevas y valida +3 / +3 / +5 y recálculo en 2 cuentas
psql -U postgres -d bfn_medallion -f sql/06_pruebas/04_incremental.sql

# 5) Control de saldos: recalcula desde cero y compara contra gold.fact_saldo_cuenta (0 diferencias)
psql -U postgres -d bfn_medallion -f sql/06_pruebas/05_control_saldos.sql
```

`04_incremental.sql` inserta 3 filas de prueba en `operacional.transaccion`; para volver a los conteos iniciales, ejecutar `99_reiniciar.sql` seguido de `instalar.sql`.

## Fuentes

| Archivo / esquema | Contenido | Nota |
|---|---|---|
| `operacional` (esquema) | Cliente, Moneda, TipoTransaccion, Cuenta, SaldoInicialCuenta, Transaccion | Datos de `BFN_Operacional.bak`. PostgreSQL no restaura un `.bak` de SQL Server: las filas se pasaron a `INSERT` sin modificar ningún valor (`04_operacional_datos.sql`) |
| `fuentes/02_TipoCambio.csv` | Tipo de cambio USD y EUR (730 filas) | `;`, UTF-8 con BOM |
| `fuentes/03_Sucursales.xlsx` | Catálogo de sucursales (10 filas) | Archivo fuente, se conserva |
| `fuentes/03_Sucursales.csv` | La hoja `Sucursales` exportada tal cual | PostgreSQL no lee `.xlsx`; Bronze lee este CSV y guarda `03_Sucursales.xlsx` como `archivo_origen` |

## Esquemas

| Esquema | Rol |
|---|---|
| `operacional` | Fuente |
| `bronze` | Crudo, append-only, una versión nueva por cambio (hash SHA-256 por fila) |
| `silver` | Limpio, tipado, deduplicado y validado; una versión vigente por clave |
| `gold` | Modelo dimensional (`dim_*`, `fact_*`) |
| `ctl` | Marcas de agua, parámetros, secuencia de lotes y funciones de apoyo |
| `etl` | Orquestadores `load_bronze`, `load_silver`, `load_gold`, `load_all` |

## Convenciones de nombres

- `snake_case` en todo.
- Bronze y Silver: `<sistema origen>_<tabla origen>` → `bfn_cliente`, `bfn_saldo_inicial_cuenta`, `csv_tipo_cambio`, `xlsx_sucursales`.
- Gold: `dim_<entidad>` / `fact_<entidad>`; claves subrogadas `<entidad>_key`.
- Columnas técnicas con prefijo `dwh_`: `dwh_bronze_id`, `dwh_silver_id`, `dwh_row_hash`, `dwh_batch_id`, `dwh_load_date`, `dwh_update_date`.
- Procedimientos de carga: `<capa>.load_<tabla>()`; orquestadores `etl.load_<capa>()`.
- Las entidades y columnas de negocio conservan el nombre en español de la fuente.

## Estrategia incremental

| Destino | Cómo detecta lo nuevo | Marca de agua (`ctl.control_carga`) |
|---|---|---|
| `bronze.bfn_transaccion` | `id_transaccion > marca` | `bronze.bfn_transaccion` |
| Demás tablas Bronze | Hash SHA-256 de la fila contra la última versión guardada de la clave | — |
| Silver | `dwh_bronze_id > marca`; upsert que solo toca filas que cambiaron | `silver.<tabla>` |
| Dimensiones Gold y `fact_tipo_cambio` | `dwh_batch_id` de Silver `> marca` | `gold.<tabla>` |
| `gold.fact_transaccion` | `dwh_silver_id > marca` + llave única `(id_transaccion, tipo_movimiento)` | `gold.fact_transaccion` |
| `gold.fact_saldo_cuenta` | Recalcula solo desde el primer mes afectado de cada cuenta | `gold.fact_saldo_cuenta` |

`dwh_batch_id` sale de la secuencia `ctl.seq_batch` (un valor por ejecución de cada procedimiento): identifica el lote que insertó o cambió cada fila, sin guardar ninguna auditoría.

Cada procedimiento corre dentro de la transacción del `CALL`: la carga y el avance de la marca de agua se confirman juntos o no se confirma nada.

## Reglas de validación

| Regla | Descripción |
|---|---|
| V01 | Registro duplicado (misma clave de negocio) |
| V02 | Monto / tipo de cambio / saldo nulo o ≤ 0 |
| V03 | Fecha nula o no convertible |
| V04 | Campo obligatorio vacío |
| V05 | Tipo de transacción no existe |
| V06 | Cuenta no existe |
| V07 | Transferencia sin cuenta destino válida |
| V08 | Transferencia a la misma cuenta |
| V09 | Sucursal no existe |
| V10 | Moneda no existe |
| V11 | No hay tipo de cambio para la fecha |
| V12 | Naturaleza distinta de C o D |
| V13 | Identificación de cliente repetida |
| V14 | Cliente no existe |
| V15 | Fecha fuera del calendario de `gold.dim_fecha` (2024-01-01 … 2026-12-31) |

Las filas que incumplen una regla no pasan a Silver y no se registran en ninguna tabla.

## Conteos esperados (carga inicial)

| Tabla | Filas |
|---|---|
| `bronze.bfn_moneda` / `bfn_tipo_transaccion` / `bfn_cliente` / `bfn_cuenta` / `bfn_saldo_inicial_cuenta` | 4 / 5 / 200 / 300 / 300 |
| `bronze.bfn_transaccion` | 4 999 (el registro sin `id_transaccion` no se extrae) |
| `bronze.csv_tipo_cambio` / `bronze.xlsx_sucursales` | 730 / 10 |
| `silver.bfn_moneda` / `bfn_tipo_transaccion` / `xlsx_sucursales` | 4 / 5 / 10 |
| `silver.csv_tipo_cambio` | 1 188 (396 días × 3 monedas) |
| `silver.bfn_cliente` / `bfn_cuenta` / `bfn_saldo_inicial_cuenta` | 198 / 296 / 296 |
| `silver.bfn_transaccion` | 4 922 |
| `gold.dim_fecha` / `gold.fact_tipo_cambio` | 1 096 / 1 188 |
| `gold.fact_transaccion` | 5 918 (4 922 ORIGEN + 996 DESTINO) |
| `gold.fact_saldo_cuenta` | 3 848 (296 cuentas × 13 meses) |

Una segunda ejecución sin cambios en la fuente no agrega ni modifica filas.

## Estructura

```
docs/                         diagramas, documento técnico y evidencias de las pruebas
fuentes/                      archivos CSV / Excel
sql/
├─ instalar.sql               crea todo en orden (\ir)
├─ 00_setup/                  base, esquemas, fuente operacional, reinicio
├─ 01_control/                ctl: marcas de agua, parámetros, funciones
├─ 02_bronze/                 DDL + load_* de las 8 tablas
├─ 03_silver/                 DDL + load_* con reglas V01–V15
├─ 04_gold/                   DDL + dimensiones y hechos
├─ 05_orquestacion/           etl.load_bronze / load_silver / load_gold / load_all
└─ 06_pruebas/                aceptación, re-ejecución, incremental, control de saldos
```

## Commits

[Conventional Commits](https://www.conventionalcommits.org/es/) en español: `feat(bronze): …`, `feat(silver): …`, `fix(gold): …`, `test(pruebas): …`, `docs(readme): …`. Un commit por tarea.
