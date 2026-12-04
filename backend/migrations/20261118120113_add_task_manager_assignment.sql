
-- Keep the immutable task initiator (created_by) for audit and workflow ownership.
-- manager_id is an independent assignee; NULL means the original initiator.
alter table public.tasks
  add column if not exists manager_id uuid references public.profiles(id) on delete set null;
comment on column public.tasks.manager_id is
  'Assigned manager. NULL preserves the original task initiator as manager.';

create or replace function public.local_assign_manager(
  p_token text, p_task_id uuid, p_manager_id uuid, p_expected_version integer
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  actor_id uuid;
  previous_task public.tasks%rowtype;
  new_task public.tasks%rowtype;
begin
  actor_id := private.local_actor(p_token);
  if actor_id is null then
    raise exception 'Сессия истекла или недействительна' using errcode = '28000';
  end if;
  perform set_config('request.jwt.claim.sub', actor_id::text, true);

  select * into previous_task from public.tasks where id = p_task_id for update;
  if not found or not private.can_view_task(p_task_id) then
    raise exception 'Заявка недоступна' using errcode = '42501';
  end if;
  if not private.has_permission(actor_id,'tasks.assign') then
    raise exception 'Недостаточно прав на назначение менеджера' using errcode = '42501';
  end if;
  if previous_task.status in ('completed','cancelled') then
    raise exception 'Заявка закрыта' using errcode = '22023';
  end if;
  if p_expected_version is null or previous_task.version <> p_expected_version then
    raise exception 'Version conflict: reload task before editing' using errcode = '40001';
  end if;
  if p_manager_id is null or not exists (
    select 1 from public.profiles p
     where p.id = p_manager_id and p.active
       and private.has_permission(p.id,'tasks.create')
  ) then
    raise exception 'Недоступный менеджер' using errcode = '22023';
  end if;
  if coalesce(previous_task.manager_id, previous_task.created_by) = p_manager_id then
    return jsonb_build_object('task',to_jsonb(previous_task));
  end if;

  update public.tasks
     set manager_id=p_manager_id, version=version+1, updated_at=now()
   where id = p_task_id returning * into new_task;
  insert into public.task_events(task_id,actor_id,action,details)
  values(p_task_id,actor_id,'assign_manager',
         jsonb_build_object('before',to_jsonb(previous_task),'after',to_jsonb(new_task),
                            'payload',jsonb_build_object('manager_id',p_manager_id)));
  return jsonb_build_object('task',to_jsonb(new_task));
end;
$$;

revoke all on function public.local_assign_manager(text,uuid,uuid,integer) from public, anon, authenticated;
grant execute on function public.local_assign_manager(text,uuid,uuid,integer) to service_role;
