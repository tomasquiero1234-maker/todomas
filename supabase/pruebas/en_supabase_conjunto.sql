-- =====================================================================
--  TODOmás · pruebas/en_supabase_conjunto.sql
--  Prueba los pendientes en conjunto con las cuentas reales, SIN dejar
--  rastro: todo pasa dentro de un bloque que se deshace al final (no
--  quedan pendientes, avisos ni cambios).
--
--  Córrelo después de 07_pendientes_en_conjunto.sql: pégalo en el SQL
--  Editor y toca Run. Todas las filas deben decir OK.
--  Necesita 3 personas activas: quien recibe pedidos (Tomás) y dos más.
-- =====================================================================

create or replace function pg_temp.probar_conjunto()
returns table (n int, resultado text, prueba text)
language plpgsql as $f$
declare
  res text[] := '{}';
  v_tomas uuid;   -- recibe pedidos (admin)
  v_a uuid;       -- persona A
  v_b uuid;       -- persona B
  v_task uuid;
  v_priv uuid;
  v_priv2 uuid;
  v_req uuid;
  v_int int;
  v_bool boolean;
  v_txt text;
  v_pos double precision;
  v_pos2 double precision;
  q record;
begin
  select id into v_tomas from public.profiles where active and accepts_requests order by created_at limit 1;
  select id into v_a from public.profiles where active and not accepts_requests order by created_at limit 1;
  select id into v_b from public.profiles where active and not accepts_requests and id <> v_a order by created_at limit 1;
  if v_tomas is null or v_a is null or v_b is null then
    return query select 1, 'FALTA'::text, 'Se necesitan 3 personas activas: quien recibe pedidos y dos más'::text;
    return;
  end if;

  begin
    perform set_config('role', 'authenticated', true);

    -- ---------- A crea un pendiente en conjunto con Tomás ----------
    perform set_config('request.jwt.claim.sub', v_a::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
    insert into public.tasks (created_by, assignee_id, title, priority)
    values (v_a, v_a, 'PRUEBA en conjunto', 2) returning id into v_task;
    insert into public.task_members (task_id, user_id) values (v_task, v_tomas);
    res := array_append(res, 'OK|A crea un pendiente en conjunto con Tomás'::text);

    select * into q from public.get_queue(v_tomas) where task_id = v_task;
    res := array_append(res, (case when q.can_see and q.is_joint and q.title = 'PRUEBA en conjunto'
      then 'OK' else 'FALLO' end) || '|A lo ve en la cola de Tomás, con detalle y marcado "en conjunto"');
    res := array_append(res, (case when q.can_move then 'OK' else 'FALLO' end) || '|A lo puede mover en la cola de Tomás (participa)');
    select count(*) into v_int from public.get_queue(v_tomas) g
    where g.can_move and not exists (
      select 1 from public.tasks t where t.id = g.task_id and t.created_by = t.assignee_id
        and (t.assignee_id = v_a or exists (select 1 from public.task_members m where m.task_id = t.id and m.user_id = v_a)));
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|A no puede mover en la cola de Tomás nada en lo que no participa');

    -- ---------- Tomás ----------
    perform set_config('request.jwt.claim.sub', v_tomas::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_tomas, 'role', 'authenticated')::text, true);
    select count(*) into v_int from public.tasks where id = v_task;
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|Tomás lo ve en su tablero');

    select count(*) into v_int from public.notifications
    where task_id = v_task and type = 'joint_added' and user_id = v_tomas;
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|A Tomás le llega el aviso de que lo sumaron');

    update public.tasks set title = 'PRUEBA en conjunto (editada)', status = 'doing' where id = v_task;
    get diagnostics v_int = row_count;
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|Tomás lo puede editar y mover a En curso');

    begin
      update public.tasks set is_private = true where id = v_task;
      res := array_append(res, 'FALLO|Tomás NO puede hacerlo privado (solo quien lo creó)'::text);
    exception when others then
      res := array_append(res, (case when sqlerrm like '%TODOMAS_ONLY_CREATOR%' then 'OK' else 'FALLO' end)
        || '|Tomás NO puede hacerlo privado (solo quien lo creó)');
    end;

    delete from public.tasks where id = v_task;
    get diagnostics v_int = row_count;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|Tomás NO lo puede borrar (solo quien lo creó)');

    -- ---------- B (no participa) ----------
    perform set_config('request.jwt.claim.sub', v_b::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
    select count(*) into v_int from public.tasks where id = v_task;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|B no ve el detalle');

    select * into q from public.get_queue(v_tomas) where task_id = v_task;
    res := array_append(res, (case when q.task_id is not null and not q.can_see and q.title is null
      and q.requester_id = v_tomas and not q.is_joint and not q.can_move then 'OK' else 'FALLO' end)
      || '|B lo ve en la cola como "Tarea de Tomás", sin detalle y sin poder moverlo');

    update public.tasks set title = 'hackeado' where id = v_task;
    get diagnostics v_int = row_count;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|B no lo puede editar');

    update public.tasks set position = position - 5000 where id = v_task;
    get diagnostics v_int = row_count;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|B (no participa) no le cambia el orden');

    begin
      insert into public.task_members (task_id, user_id) values (v_task, v_b);
      res := array_append(res, 'FALLO|B no se puede sumar sola'::text);
    exception when others then
      res := array_append(res, 'OK|B no se puede sumar sola'::text);
    end;

    -- ---------- Un solo orden: cualquiera de los que participan lo reordena ----------
    perform set_config('request.jwt.claim.sub', v_a::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
    select position into v_pos from public.tasks where id = v_task;
    update public.tasks set position = v_pos + 1000 where id = v_task;
    select position into v_pos2 from public.tasks where id = v_task;
    res := array_append(res, (case when v_pos2 = v_pos + 1000 then 'OK' else 'FALLO' end) || '|A (participa) cambia el orden, también en la cola de Tomás');

    perform set_config('request.jwt.claim.sub', v_tomas::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_tomas, 'role', 'authenticated')::text, true);
    update public.tasks set position = v_pos + 2000 where id = v_task;
    select position into v_pos2 from public.tasks where id = v_task;
    res := array_append(res, (case when v_pos2 = v_pos + 2000 then 'OK' else 'FALLO' end) || '|Tomás también lo reordena');

    -- ---------- Comentario y Done avisan a A ----------
    insert into public.task_comments (task_id, author_id, body) values (v_task, v_tomas, 'Comentario de prueba');
    update public.tasks set status = 'done' where id = v_task;
    perform set_config('request.jwt.claim.sub', v_a::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
    select count(*) into v_int from public.notifications where task_id = v_task and user_id = v_a and type = 'comment';
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|A recibe aviso del comentario de Tomás');
    select count(*) into v_int from public.notifications where task_id = v_task and user_id = v_a and type = 'joint_done';
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|A recibe aviso cuando Tomás lo marca Done');
    select count(*) into v_int from public.notifications where task_id = v_task and email_status <> 'skipped';
    -- (las notificaciones son de A: solo puede contar las suyas)
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|Los avisos en conjunto no van por email');

    -- ---------- Privado entre A y B: Tomás (admin) no lo ve ----------
    insert into public.tasks (created_by, assignee_id, title, is_private)
    values (v_a, v_a, 'PRUEBA privado A+B', true) returning id into v_priv;
    insert into public.task_members (task_id, user_id) values (v_priv, v_b);

    perform set_config('request.jwt.claim.sub', v_b::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
    select count(*) into v_int from public.tasks where id = v_priv;
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|Privado en conjunto: B (participa) lo ve');

    perform set_config('request.jwt.claim.sub', v_tomas::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_tomas, 'role', 'authenticated')::text, true);
    select count(*) into v_int from public.tasks where id = v_priv;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|Privado en conjunto: Tomás (admin, no participa) NO lo ve');

    -- ---------- Privado entre A y Tomás: no aparece en la cola ----------
    perform set_config('request.jwt.claim.sub', v_a::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
    insert into public.tasks (created_by, assignee_id, title, is_private)
    values (v_a, v_a, 'PRUEBA privado A+Tomás', true) returning id into v_priv2;
    insert into public.task_members (task_id, user_id) values (v_priv2, v_tomas);
    perform set_config('request.jwt.claim.sub', v_b::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);
    select count(*) into v_int from public.get_queue(v_tomas) where task_id = v_priv2;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|Privado con Tomás: no aparece en su cola (ni en el conteo)');

    -- ---------- En un pedido no se puede sumar gente ----------
    perform set_config('request.jwt.claim.sub', v_a::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
    insert into public.tasks (created_by, assignee_id, title)
    values (v_a, v_tomas, 'PRUEBA pedido') returning id into v_req;
    begin
      insert into public.task_members (task_id, user_id) values (v_req, v_b);
      res := array_append(res, 'FALLO|A un pedido no se le pueden sumar personas'::text);
    exception when others then
      res := array_append(res, (case when sqlerrm like '%TODOMAS_JOINT_ONLY_OWN%' then 'OK' else 'FALLO' end)
        || '|A un pedido no se le pueden sumar personas');
    end;

    -- ---------- Salir y sacar ----------
    delete from public.task_members where task_id = v_priv and user_id = v_b;
    get diagnostics v_int = row_count;
    res := array_append(res, (case when v_int = 1 then 'OK' else 'FALLO' end) || '|Quien lo creó puede sacar a alguien');

    perform set_config('request.jwt.claim.sub', v_tomas::text, true),
            set_config('request.jwt.claims', json_build_object('sub', v_tomas, 'role', 'authenticated')::text, true);
    delete from public.task_members where task_id = v_task and user_id = v_tomas;
    get diagnostics v_int = row_count;
    select count(*) into v_int from public.tasks where id = v_task;
    res := array_append(res, (case when v_int = 0 then 'OK' else 'FALLO' end) || '|Tomás se puede salir y deja de verlo');

    raise exception 'TODOMAS_PRUEBA_TERMINADA';
  exception when others then
    if sqlerrm <> 'TODOMAS_PRUEBA_TERMINADA' then
      res := array_append(res, ('FALLO|Error inesperado: ' || sqlerrm)::text);
    end if;
  end;
  -- aquí ya se deshizo todo lo de arriba

  return query
  select u.o::int, split_part(u.x, '|', 1), split_part(u.x, '|', 2)
  from unnest(res) with ordinality as u(x, o);
end $f$;

select * from pg_temp.probar_conjunto();
