CREATE OR REPLACE FUNCTION private.task_delete_prepare(p_task_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 actor uuid := auth.uid();
 task_no bigint;
 req private.task_delete_requests%rowtype;
begin
 if actor is null or not private.has_permission(actor,'tasks.delete') then
  raise exception 'Нет прав на удаление заявки' using errcode='42501';
 end if;
 select number into task_no from public.tasks where id=p_task_id for update;
 if not found then raise exception 'Заявка уже удалена или не найдена' using errcode='22023'; end if;
 if not private.can_view_task(p_task_id) then
  raise exception 'Заявка недоступна' using errcode='42501';
 end if;
 select * into req from private.task_delete_requests where task_id=p_task_id for update;
 if found then
  if req.requested_by is distinct from actor then
   -- Superuser may recover a partially completed deletion if another worker
   -- lost access. Rotate the token so their prior request cannot finalize it.
   if private.user_role(actor) <> 'superuser' then
    raise exception 'Удаление этой заявки уже выполняется другим сотрудником' using errcode='40001';
   end if;
   update private.task_delete_requests
   set requested_by=actor,delete_token=gen_random_uuid(),requested_at=now()
   where task_id=p_task_id returning * into req;
  end if;
 else
  insert into private.task_delete_requests(task_id,requested_by)
  values(p_task_id,actor) returning * into req;
 end if;
 return jsonb_build_object('token',req.delete_token,'number',task_no);
end $function$;