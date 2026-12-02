-- =====================================================================
--  TODOmás · 09_cola_compartida.sql
--  En la cola de Tomás, quienes participan en un pendiente en conjunto
--  también lo pueden subir o bajar arrastrando (un solo orden para todos).
--  get_queue ahora entrega el número de orden de cada fila (sin detalle) y
--  si quien mira la puede mover. Córrelo después de 08_orden_compartido.sql.
-- =====================================================================

drop function if exists public.get_queue(uuid);
create or replace function public.get_queue(p_receiver uuid)
returns table (
  task_id uuid,
  queue_pos integer,
  status text,
  priority smallint,
  due_date date,
  due_time time,
  requester_id uuid,
  is_request boolean,
  can_see boolean,
  title text,
  client text,
  created_at timestamptz,
  is_joint boolean,
  "position" double precision,  -- solo el número (para reordenar arrastrando), sin detalle
  can_move boolean              -- ¿quien mira puede cambiarle el lugar en la cola?
)
language sql stable security definer set search_path = public as $$
  select q.id, q.pos, q.status, q.priority, q.due_date, q.due_time,
         case when q.created_by <> q.assignee_id then q.created_by else p_receiver end,
         q.created_by <> q.assignee_id,
         q.can_see,
         case when q.can_see then q.title end,
         case when q.can_see then q.client end,
         q.created_at,
         q.can_see and exists (select 1 from task_members m where m.task_id = q.id),
         q.position,
         -- quien recibe la cola mueve todo; en un pendiente en conjunto, también quienes participan
         q.status = 'todo' and (q.assignee_id = auth.uid()
           or (q.created_by = q.assignee_id
               and exists (select 1 from task_members m where m.task_id = q.id and m.user_id = auth.uid())))
  from (
    select t.*,
           (row_number() over (order by (t.status = 'doing') desc, t.position, t.created_at))::int as pos,
           (t.created_by = auth.uid() or t.assignee_id = auth.uid()
            or exists (select 1 from task_members m where m.task_id = t.id and m.user_id = auth.uid())
            or exists (select 1 from task_shares s where s.task_id = t.id and s.user_id = auth.uid())) as can_see
    from tasks t
    where public.is_on_board(t.id, t.assignee_id, p_receiver)
      and t.status <> 'done'
      and not t.is_private
  ) q
  where public.is_active_user()
    and exists (select 1 from profiles r where r.id = p_receiver and r.accepts_requests)
  order by q.pos;
$$;

revoke execute on function public.get_queue(uuid) from public, anon;
grant execute on function public.get_queue(uuid) to authenticated;

notify pgrst, 'reload schema';

select 'sí' as cola_compartida
where exists (
  select 1 from information_schema.routines r
  join information_schema.parameters p on p.specific_name = r.specific_name
  where r.routine_schema = 'public' and r.routine_name = 'get_queue' and p.parameter_name = 'can_move'
);
