-- =====================================================================
--  TODOmás · 07_pendientes_en_conjunto.sql
--  Pendientes en conjunto: una tarea que hacen entre dos o más personas.
--  Todas la ven en su tablero y la pueden editar, mover y comentar;
--  quien la creó decide con quién y si es privada.
--  Si participa Tomás y no es privada, cuenta en su cola como "Tarea de Tomás".
--
--  Pégalo completo en el SQL Editor y toca Run. Se puede volver a correr.
--  (Lo mismo ya quedó incluido en 01_esquema.sql.)
-- =====================================================================

-- Pendientes en conjunto: otras personas que también lo hacen (además de quien lo creó).
-- Lo ven en su tablero y lo pueden editar, mover y comentar. Solo en tareas propias, no en pedidos.
create table if not exists public.task_members (
  task_id uuid not null references public.tasks(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  added_by uuid references public.profiles(id) on delete set null,
  added_at timestamptz not null default now(),
  primary key (task_id, user_id)
);
create index if not exists task_members_user_idx on public.task_members (user_id);

alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications add constraint notifications_type_check check (type in
  ('new_request', 'done', 'date_changed', 'cancelled', 'comment', 'due_soon', 'digest', 'reset_request',
   'joint_added', 'joint_done'));

-- ¿Participo en este pendiente en conjunto?
create or replace function public.is_task_member(p_task uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from task_members where task_id = p_task and user_id = auth.uid());
$$;

-- ¿Está este pendiente en el tablero de p_user? (lo tiene que hacer o participa)
create or replace function public.is_on_board(p_task uuid, p_assignee uuid, p_user uuid) returns boolean
language sql stable set search_path = public as $$
  select p_assignee = p_user
      or exists (select 1 from task_members m where m.task_id = p_task and m.user_id = p_user);
$$;

-- ¿Puedo ver el detalle de este pendiente?
create or replace function public.can_see_task(p_task uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_active_user() and exists (
    select 1 from tasks t
    where t.id = p_task
      and (t.created_by = auth.uid()
           or t.assignee_id = auth.uid()
           or public.is_task_member(t.id)
           or (not t.is_private and public.is_shared_with_me(t.id))));
$$;

-- ¿Puedo editarlo / adjuntarle archivos? (quien lo creó, quien lo tiene que hacer o quien participa)
create or replace function public.can_edit_task(p_task uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_active_user() and exists (
    select 1 from tasks t
    where t.id = p_task
      and (t.created_by = auth.uid() or t.assignee_id = auth.uid() or public.is_task_member(t.id)));
$$;

-- p_assignee: la persona en cuyo tablero se ordena (incluye los pendientes en conjunto en que participa)
create or replace function public.auto_position(
  p_assignee uuid, p_date date, p_time time, p_prio smallint, p_exclude uuid)
returns double precision
language plpgsql stable security definer set search_path = public as $$
declare
  r record;
  prev double precision;
begin
  for r in
    select t.position, t.due_date, t.due_time, t.priority
    from tasks t
    where public.is_on_board(t.id, t.assignee_id, p_assignee)
      and t.status = 'todo' and t.id is distinct from p_exclude
    order by t.position, t.created_at
  loop
    if public.goes_before(p_date, p_time, p_prio, r.due_date, r.due_time, r.priority) then
      return case when prev is null then r.position - 1 else (prev + r.position) / 2 end;
    end if;
    prev := r.position;
  end loop;
  return coalesce(prev, 0) + 1;
end $$;

-- ¿En qué tablero se ordena un pendiente? Si participa alguien que recibe pedidos
-- (Tomás), en el suyo: así el orden de su cola es uno solo y lo decide él.
create or replace function public.task_anchor(p_task uuid, p_assignee uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from profiles where id = p_assignee and accepts_requests) then p_assignee
    else coalesce((select m.user_id from task_members m join profiles p on p.id = m.user_id
                   where m.task_id = p_task and p.accepts_requests
                   order by m.added_at, m.user_id limit 1), p_assignee)
  end;
$$;

create or replace function public.tasks_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  is_request boolean := old.created_by <> old.assignee_id;
  anchor uuid;
begin
  if new.created_by is distinct from old.created_by
     or new.assignee_id is distinct from old.assignee_id then
    raise exception 'TODOMAS_NO_REASSIGN';
  end if;

  -- pendientes en conjunto: todos editan y mueven, pero solo quien lo creó decide si es privado
  if uid is not null and not is_request then
    if new.is_private is distinct from old.is_private and uid <> old.created_by then
      raise exception 'TODOMAS_ONLY_CREATOR';
    end if;
    -- si participa quien recibe pedidos, el orden lo decide él en su cola
    -- (pg_trigger_depth() > 1: lo reubica el propio sistema al sumar a alguien)
    if new.position is distinct from old.position and pg_trigger_depth() = 1 then
      anchor := public.task_anchor(old.id, old.assignee_id);
      if anchor <> uid and exists (select 1 from profiles where id = anchor and accepts_requests) then
        new.position := old.position;
      end if;
    end if;
  end if;

  if uid is not null and is_request then
    if uid = old.created_by then
      -- el banquero no mueve el estado ni el orden de la cola de Tomás
      if new.status is distinct from old.status
         or new.position is distinct from old.position
         or new.done_note is distinct from old.done_note then
        raise exception 'TODOMAS_ONLY_ASSIGNEE';
      end if;
    elsif uid = old.assignee_id then
      -- Tomás puede mover el estado, el orden y la fecha; el contenido y la prioridad son del banquero
      if new.title is distinct from old.title
         or new.detail is distinct from old.detail
         or new.client is distinct from old.client
         or new.priority is distinct from old.priority then
        raise exception 'TODOMAS_ONLY_REQUESTER';
      end if;
    end if;
  end if;

  if is_request then
    new.is_private := false;
  end if;
  new.recurring_id := old.recurring_id;
  new.created_at := old.created_at;
  new.updated_at := now();

  if new.status is distinct from old.status then
    new.started_at := case when new.status = 'doing' and old.started_at is null then now() else old.started_at end;
    new.completed_at := case when new.status = 'done' then now() end;
  else
    new.started_at := old.started_at;
    new.completed_at := old.completed_at;
  end if;

  -- si no lo reordenaron a mano pero cambió la fecha/prioridad (o volvió a pendiente), se reubica solo
  if new.status = 'todo' and new.position is not distinct from old.position and (
       old.status <> 'todo'
       or new.due_date is distinct from old.due_date
       or new.due_time is distinct from old.due_time
       or new.priority is distinct from old.priority) then
    new.position := public.auto_position(public.task_anchor(new.id, new.assignee_id),
                                         new.due_date, new.due_time, new.priority, new.id);
  end if;
  return new;
end $$;

create or replace function public.tasks_after_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
begin
  if tg_op = 'INSERT' then
    if new.created_by <> new.assignee_id then
      insert into notifications (user_id, task_id, type, actor_id, payload)
      values (new.assignee_id, new.id, 'new_request', new.created_by, public.task_payload(new));
    end if;
    return new;

  elsif tg_op = 'UPDATE' then
    if new.is_private and not old.is_private then
      delete from task_shares where task_id = new.id;
    end if;
    -- pendiente en conjunto terminado: avisa a los demás participantes
    if new.created_by = new.assignee_id and new.status = 'done' and old.status <> 'done' then
      insert into notifications (user_id, task_id, type, actor_id, payload)
      select p.who, new.id, 'joint_done', coalesce(uid, new.created_by), public.task_payload(new)
      from (select new.assignee_id as who
            union select m.user_id from task_members m where m.task_id = new.id) p
      where p.who is distinct from uid
        and exists (select 1 from task_members m where m.task_id = new.id);
    end if;
    if new.created_by <> new.assignee_id then
      if new.status = 'done' and old.status <> 'done' then
        insert into notifications (user_id, task_id, type, actor_id, payload)
        values (new.created_by, new.id, 'done', new.assignee_id, public.task_payload(new));
      end if;
      if new.status <> 'done' and (new.due_date is distinct from old.due_date
                                   or new.due_time is distinct from old.due_time) then
        insert into notifications (user_id, task_id, type, actor_id, payload)
        values (case when uid = new.assignee_id then new.created_by else new.assignee_id end,
                new.id, 'date_changed', coalesce(uid, new.created_by),
                public.task_payload(new) || jsonb_build_object(
                  'old_due_date', old.due_date,
                  'old_due_time', to_char(old.due_time, 'HH24:MI')));
      end if;
    end if;
    return new;

  else  -- DELETE: si el banquero borra un pedido abierto, se le avisa a Tomás
    if old.created_by <> old.assignee_id and old.status <> 'done' then
      insert into notifications (user_id, task_id, type, actor_id, payload)
      values (old.assignee_id, null, 'cancelled', old.created_by, public.task_payload(old));
    end if;
    return old;
  end if;
end $$;

-- Comentarios: avisan dentro de la app (sin email) a quien pidió, a quien lo hace y a quienes participan
create or replace function public.comments_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into notifications (user_id, task_id, type, actor_id, payload)
  select distinct r.uid, t.id, 'comment', new.author_id,
         public.task_payload(t) || jsonb_build_object('comment', left(new.body, 280))
  from tasks t
  cross join lateral (
    select unnest(array[t.created_by, t.assignee_id])
    union select m.user_id from task_members m where m.task_id = t.id
  ) as r(uid)
  where t.id = new.task_id and r.uid <> new.author_id;
  return new;
end $$;

-- Pendientes en conjunto: solo en tareas propias (no en pedidos), con personas activas
create or replace function public.task_members_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  t public.tasks;
begin
  select * into t from tasks where id = new.task_id;
  if not found or t.created_by <> t.assignee_id then
    raise exception 'TODOMAS_JOINT_ONLY_OWN';
  end if;
  if new.user_id = t.assignee_id then
    raise exception 'TODOMAS_JOINT_SELF';
  end if;
  if not exists (select 1 from profiles where id = new.user_id and active) then
    raise exception 'TODOMAS_FORBIDDEN';
  end if;
  new.added_by := coalesce(auth.uid(), t.created_by);
  new.added_at := now();
  return new;
end $$;

create or replace function public.task_members_after_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  t public.tasks;
begin
  select * into t from tasks where id = new.task_id;
  -- ya participa: no hace falta compartírselo aparte
  delete from task_shares where task_id = new.task_id and user_id = new.user_id;
  if new.user_id is distinct from auth.uid() then
    insert into notifications (user_id, task_id, type, actor_id, payload)
    values (new.user_id, t.id, 'joint_added', new.added_by, public.task_payload(t));
  end if;
  -- si se suma quien recibe pedidos, el pendiente toma su lugar en su cola
  if t.status = 'todo' and public.task_anchor(t.id, t.assignee_id) = new.user_id
     and new.user_id <> t.assignee_id then
    update tasks
    set position = public.auto_position(new.user_id, t.due_date, t.due_time, t.priority, t.id)
    where id = t.id;
  end if;
  return new;
end $$;

-- Qué avisos van también por email (comentarios y pendientes en conjunto: solo en la app)
create or replace function public.notifications_before_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.type in ('comment', 'joint_added', 'joint_done') or not public.emails_enabled() or not exists (
       select 1 from profiles p
       where p.id = new.user_id and p.active and p.email_notifications) then
    new.email_status := 'skipped';
  end if;
  return new;
end $$;

drop trigger if exists todomas_task_members_before_insert on public.task_members;
create trigger todomas_task_members_before_insert
  before insert on public.task_members
  for each row execute function public.task_members_before_insert();

drop trigger if exists todomas_task_members_after_insert on public.task_members;
create trigger todomas_task_members_after_insert
  after insert on public.task_members
  for each row execute function public.task_members_after_insert();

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
  is_joint boolean
)
language sql stable security definer set search_path = public as $$
  select q.id, q.pos, q.status, q.priority, q.due_date, q.due_time,
         case when q.created_by <> q.assignee_id then q.created_by else p_receiver end,
         q.created_by <> q.assignee_id,
         q.can_see,
         case when q.can_see then q.title end,
         case when q.can_see then q.client end,
         q.created_at,
         q.can_see and exists (select 1 from task_members m where m.task_id = q.id)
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

create or replace function public.run_morning(p_today date) returns void
language plpgsql security definer set search_path = public as $$
begin
  -- "Por vencer" (atrasados, hoy y mañana) para quienes no reciben pedidos
  -- (lo que les toca hacer y los pendientes en conjunto en que participan)
  insert into notifications (user_id, type, payload)
  select b.uid, 'due_soon', jsonb_build_object(
           'count', count(*),
           'items', jsonb_agg(jsonb_build_object(
              'task_id', t.id, 'title', t.title, 'due_date', t.due_date,
              'due_time', to_char(t.due_time, 'HH24:MI'), 'priority', t.priority)
              order by t.due_date, t.due_time nulls last))
  from (select x.assignee_id as uid, x.id from tasks x
        union select m.user_id, m.task_id from task_members m) b
  join tasks t on t.id = b.id
  join profiles p on p.id = b.uid and p.active and not p.accepts_requests
  where t.status <> 'done' and t.due_date is not null and t.due_date <= p_today + 1
  group by b.uid;

  -- Resumen del día para quien recibe pedidos (incluye lo que vence)
  insert into notifications (user_id, type, payload)
  select p.id, 'digest', jsonb_build_object(
      'date', p_today,
      'open', (select count(*) from tasks t where public.is_on_board(t.id, t.assignee_id, p.id) and t.status <> 'done'),
      'doing', (select count(*) from tasks t where public.is_on_board(t.id, t.assignee_id, p.id) and t.status = 'doing'),
      'due_soon', (select count(*) from tasks t where public.is_on_board(t.id, t.assignee_id, p.id) and t.status <> 'done'
                     and t.due_date <= p_today + 1),
      'new_24h', (select count(*) from tasks t where t.assignee_id = p.id and t.created_by <> p.id
                    and t.created_at > now() - interval '24 hours'),
      'items', coalesce((
        select jsonb_agg(x.item order by x.ord)
        from (
          select row_number() over (order by (t.status = 'doing') desc, t.position, t.created_at) as ord,
                 jsonb_build_object(
                   'task_id', t.id, 'title', t.title, 'status', t.status,
                   'due_date', t.due_date, 'due_time', to_char(t.due_time, 'HH24:MI'),
                   'priority', t.priority, 'client', t.client,
                   'requester_name', case when t.created_by <> t.assignee_id
                     then (select q.full_name from profiles q where q.id = t.created_by) end) as item
          from tasks t
          where public.is_on_board(t.id, t.assignee_id, p.id) and t.status <> 'done'
          order by 1
          limit 20
        ) x), '[]'::jsonb))
  from profiles p
  where p.active and p.accepts_requests;
end $$;

-- Reglas de acceso
alter table public.task_members enable row level security;
drop policy if exists tasks_select on public.tasks;
create policy tasks_select on public.tasks for select to authenticated
  using (public.is_active_user() and (
    created_by = auth.uid()
    or assignee_id = auth.uid()
    or public.is_task_member(id)
    or (not is_private and public.is_shared_with_me(id))));
drop policy if exists tasks_update on public.tasks;
create policy tasks_update on public.tasks for update to authenticated
  using (public.is_active_user() and (created_by = auth.uid() or assignee_id = auth.uid() or public.is_task_member(id)))
  with check (created_by = auth.uid() or assignee_id = auth.uid() or public.is_task_member(id));
drop policy if exists members_select on public.task_members;
create policy members_select on public.task_members for select to authenticated
  using (user_id = auth.uid() or public.can_see_task(task_id));
drop policy if exists members_insert on public.task_members;
create policy members_insert on public.task_members for insert to authenticated
  with check (public.is_task_creator(task_id) and user_id <> auth.uid());
drop policy if exists members_delete on public.task_members;
create policy members_delete on public.task_members for delete to authenticated
  using (public.is_active_user() and (public.is_task_creator(task_id) or user_id = auth.uid()));

-- Permisos
grant select, insert, update, delete on public.task_members to authenticated;
grant select, insert, update, delete on public.task_members to service_role;
grant execute on function public.is_task_member(uuid) to authenticated, service_role;
revoke execute on function public.task_anchor(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.is_on_board(uuid, uuid, uuid) from public, anon, authenticated;
revoke execute on function public.get_queue(uuid) from public, anon;
grant execute on function public.get_queue(uuid) to authenticated;

do $$
begin
  alter publication supabase_realtime add table public.task_members;
exception when duplicate_object then null;
end $$;

-- Que la API de Supabase vea la tabla nueva de inmediato
notify pgrst, 'reload schema';

-- Verificación: debe mostrar 3 filas con "sí"
select 'tabla task_members' as que, case when to_regclass('public.task_members') is not null then 'sí' else 'NO' end as listo
union all
select 'cola con pendientes en conjunto', case when exists (
  select 1 from information_schema.routines r
  join information_schema.parameters p on p.specific_name = r.specific_name
  where r.routine_schema = 'public' and r.routine_name = 'get_queue' and p.parameter_name = 'is_joint') then 'sí' else 'NO' end
union all
select 'avisos en conjunto', case when pg_get_constraintdef(c.oid) like '%joint_done%' then 'sí' else 'NO' end
from pg_constraint c where c.conname = 'notifications_type_check';
