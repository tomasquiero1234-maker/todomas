-- =====================================================================
--  TODOmás · 08_orden_compartido.sql
--  Pendientes en conjunto: un solo orden para todos los que participan.
--  Antes, si participaba quien recibe pedidos (Tomás), solo él cambiaba
--  el orden. Ahora cualquiera de los que participan lo puede subir o bajar,
--  y el cambio se ve en el tablero de todos y en la cola de Tomás.
--  (Los pedidos no cambian: su orden lo sigue poniendo quien los recibe.)
--  Córrelo después de 07_pendientes_en_conjunto.sql.
-- =====================================================================

create or replace function public.tasks_before_update() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  is_request boolean := old.created_by <> old.assignee_id;
begin
  if new.created_by is distinct from old.created_by
     or new.assignee_id is distinct from old.assignee_id then
    raise exception 'TODOMAS_NO_REASSIGN';
  end if;

  -- pendientes en conjunto: todos editan, mueven el estado y cambian el orden (un solo orden
  -- para todos, también en la cola de quien recibe pedidos); solo quien lo creó decide si es privado
  if uid is not null and not is_request then
    if new.is_private is distinct from old.is_private and uid <> old.created_by then
      raise exception 'TODOMAS_ONLY_CREATOR';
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

notify pgrst, 'reload schema';

select 'sí' as orden_compartido
where not exists (
  select 1 from pg_proc
  where proname = 'tasks_before_update' and pronamespace = 'public'::regnamespace
    and prosrc like '%task_anchor(old.id%'
);
