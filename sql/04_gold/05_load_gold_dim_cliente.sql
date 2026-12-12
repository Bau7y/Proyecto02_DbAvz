-- =============================================================================
-- sql/04_gold/05_load_gold_dim_cliente.sql
-- Objetivo    : Cargar gold.dim_cliente desde silver.bfn_cliente.
-- Depende de  : 00_ddl_gold.sql; silver.load_bfn_cliente; 03_ctl_semilla.sql
-- Marca agua  : gold.dim_cliente = último dwh_batch_id de silver.bfn_cliente procesado
-- Esperado    : 198 filas en la primera corrida; 0 cambios en la segunda
-- Nota        : Upsert por la clave natural id_cliente; cliente_key se conserva.
--               dwh_batch_id cambia únicamente en filas insertadas o modificadas.
-- =============================================================================
CREATE OR REPLACE PROCEDURE gold.load_dim_cliente()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id bigint := nextval('ctl.seq_batch');
    v_desde    bigint;
    v_hasta    bigint;
BEGIN
    SELECT ultimo_valor INTO v_desde
    FROM   ctl.control_carga WHERE proceso = 'gold.dim_cliente' FOR UPDATE;
    IF v_desde IS NULL THEN
        RAISE EXCEPTION 'Falta la marca de agua gold.dim_cliente en ctl.control_carga (ejecutar 03_ctl_semilla.sql).';
    END IF;

    SELECT max(dwh_batch_id) INTO v_hasta FROM silver.bfn_cliente WHERE dwh_batch_id > v_desde;
    IF v_hasta IS NULL THEN
        RETURN;   -- nada nuevo en Silver
    END IF;

    INSERT INTO gold.dim_cliente AS t
           (id_cliente, identificacion, nombre, apellido, correo, telefono,
            fecha_nacimiento, fecha_registro, estado, dwh_batch_id)
    SELECT s.id_cliente, s.identificacion, s.nombre, s.apellido, s.correo, s.telefono,
           s.fecha_nacimiento, s.fecha_registro, s.estado, v_batch_id
    FROM   silver.bfn_cliente AS s
    WHERE  s.dwh_batch_id > v_desde AND s.dwh_batch_id <= v_hasta
    ON CONFLICT (id_cliente) DO UPDATE
       SET identificacion = excluded.identificacion, nombre = excluded.nombre,
           apellido = excluded.apellido, correo = excluded.correo, telefono = excluded.telefono,
           fecha_nacimiento = excluded.fecha_nacimiento, fecha_registro = excluded.fecha_registro,
           estado = excluded.estado,
           dwh_batch_id = excluded.dwh_batch_id, dwh_update_date = localtimestamp(0)
     WHERE (t.identificacion, t.nombre, t.apellido, t.correo, t.telefono,
            t.fecha_nacimiento, t.fecha_registro, t.estado)
           IS DISTINCT FROM
           (excluded.identificacion, excluded.nombre, excluded.apellido, excluded.correo, excluded.telefono,
            excluded.fecha_nacimiento, excluded.fecha_registro, excluded.estado);

    UPDATE ctl.control_carga
       SET ultimo_valor = v_hasta, fecha_ultima_carga = localtimestamp(0)
     WHERE proceso = 'gold.dim_cliente';
END;
$$;

/* Prueba rápida (antes: CALL silver.load_bfn_cliente();):
   CALL gold.load_dim_cliente();   -- 1ª vez: 198 filas
   CALL gold.load_dim_cliente();   -- 2ª vez: sin cambios
   SELECT count(*) FROM gold.dim_cliente;
*/
