# Evidencias

Salida de los scripts de `sql/06_pruebas/`, ejecutados en orden sobre una base recién instalada (`sql/instalar.sql` + `CALL etl.load_all();`) en PostgreSQL 16. Cada archivo indica el comando y el contexto de la corrida.

| Archivo | Prueba | Resultado |
|---|---|---|
| `01_perfilado.txt` | Perfilado de calidad de la fuente `operacional` | Hallazgos de calidad de la fuente (ver sección 3.2 del documento técnico) |
| `02_aceptacion.txt` | Conteos de la carga inicial (Bronze, Silver, Gold) y descartes V01–V11 | 28/28 OK; 77 descartadas |
| `03_reejecucion.txt` | Segunda corrida sin cambios en la fuente | 0 diferencias, 0 duplicados, marcas sin cambio |
| `04_incremental.txt` | 3 transacciones nuevas (2 transferencias y 1 depósito) | Bronze +3, Silver +3, `fact_transaccion` +5; saldos recalculados solo en 2 cuentas desde 202512 |
| `05_control_saldos.txt` | `fact_saldo_cuenta` incremental vs. recálculo total | 3 848 filas, 0 diferencias |

Para repetirlas:

```bash
psql -U postgres -d bfn_medallion -f sql/06_pruebas/02_aceptacion.sql
```

`04_incremental.sql` modifica la fuente: para volver al estado inicial, `99_reiniciar.sql` + `instalar.sql`.
