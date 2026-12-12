-- =============================================================================
-- sql/02_bronze/06_load_bronze_bfn_transaccion.sql
-- Objetivo    : Cargar bronze.bfn_transaccion desde operacional.transaccion de
--               forma incremental por marca de agua.
-- Depende de  : 00_ddl_bronze.sql; 03_ctl_semilla.sql (marca bronze.bfn_transaccion)
-- Marca agua  : bronze.bfn_transaccion = último id_transaccion cargado
-- Esperado    : 4 999 filas en la carga inicial (el registro de origen 111 no
--               tiene id_transaccion y nunca se extrae); 0 en la segunda corrida
-- Nota        : WHERE id_transaccion > marca. id_transaccion = 1 aparece dos veces
--               en la fuente: ambas entran a Bronze (Silver aplica V01). Se insertan
--               ordenadas por id_transaccion y numero_referencia, así el
--               dwh_bronze_id más bajo es el de la referencia menor.
--               fecha_transaccion se guarda como texto crudo; Silver la convierte.
--               La carga y el avance de la marca van en la misma transacción.
-- =============================================================================
CREATE OR REPLACE PROCEDURE bronze.load_bfn_transaccion()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga
    WHERE  proceso = 'bronze.bfn_transaccion'
    FOR UPDATE;

    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua bronze.bfn_transaccion en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(id_transaccion) INTO v_hasta
    FROM   operacional.transaccion
    WHERE  id_transaccion > v_desde;

    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en la fuente
    END IF;

    -- 1) Solo lo nuevo en la fuente, con hash de fila
    INSERT INTO bronze.bfn_transaccion
           (id_transaccion, id_cuenta_origen, id_cuenta_destino, codigo_sucursal, id_tipo_transaccion,
            id_moneda, fecha_transaccion, fecha_registro, monto, descripcion, numero_referencia, estado,
            dwh_row_hash, dwh_batch_id)
    SELECT x.id_transaccion, x.id_cuenta_origen, x.id_cuenta_destino, x.codigo_sucursal, x.id_tipo_transaccion,
           x.id_moneda, x.fecha_transaccion, x.fecha_registro, x.monto, x.descripcion, x.numero_referencia, x.estado,
           ctl.fn_row_hash(
               x.id_transaccion::text, x.id_cuenta_origen::text, x.id_cuenta_destino::text,
               x.codigo_sucursal::text, x.id_tipo_transaccion::text, x.id_moneda::text,
               x.fecha_transaccion::text, x.fecha_registro::text, x.monto::text,
               x.descripcion::text, x.numero_referencia::text, x.estado::text),
           v_batch_id
    FROM  (SELECT o.id_transaccion, o.id_cuenta_origen, o.id_cuenta_destino,
                  o.codigo_sucursal::varchar(10) AS codigo_sucursal,
                  o.id_tipo_transaccion, o.id_moneda,
                  o.fecha_transaccion::varchar(30) AS fecha_transaccion,
                  o.fecha_registro, o.monto,
                  o.descripcion::varchar(200) AS descripcion,
                  o.numero_referencia::varchar(40) AS numero_referencia,
                  o.estado::varchar(5) AS estado
           FROM   operacional.transaccion AS o
           WHERE  o.id_transaccion > v_desde
             AND  o.id_transaccion <= v_hasta) AS x
    ORDER  BY x.id_transaccion, btrim(x.numero_referencia);

    -- 2) Avance de la marca de agua (misma transacción que la carga)
    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'bronze.bfn_transaccion';
END;
$$;

/* Prueba rápida (ejecutar por separado):
   CALL bronze.load_bfn_transaccion();   -- 1ª vez: 4 999 filas
   CALL bronze.load_bfn_transaccion();   -- 2ª vez: 0 filas
   SELECT count(*) AS filas, max(id_transaccion) AS marca FROM bronze.bfn_transaccion;
   SELECT * FROM ctl.control_carga WHERE proceso = 'bronze.bfn_transaccion';
   SELECT dwh_bronze_id, id_transaccion, numero_referencia FROM bronze.bfn_transaccion WHERE id_transaccion = 1;  -- 2 filas
*/
