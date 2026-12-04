-- Allow cancelling incomplete task-image uploads using the CRM session.
-- The cancel path is scoped to a task/slot, and registered image versions are never removed.
create or replace function public.local_cancel_asset_upload(
 p_token text, p_task_id uuid, p_slot_id uuid, p_path text default null
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
 v_actor uuid;
 v_task public.tasks%rowtype;
 v_slot public.asset_slots%rowtype;
 v_override boolean;
 v_allowed boolean;
 v_path text := nullif(p_path,'');
begin
 v_actor := private.local_actor(p_token);
 if v_actor is null then
  raise exception 'Сессия истекла или недействительна' using errcode='28000';
 end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 select * into v_task from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then
  raise exception 'Заявка недоступна' using errcode='42501';
 end if;
 select * into v_slot from public.asset_slots
  where id=p_slot_id and task_id=p_task_id for update;
 if not found then return jsonb_build_object('ok',true); end if;
 v_override := private.has_permission(v_actor,'workflow.override');
 v_allowed := case v_slot.kind
  when 'manager_reference' then
   private.has_permission(v_actor,'files.upload_manager') and (v_actor=v_task.created_by or v_override)
  when 'stylist_reference' then
   private.has_permission(v_actor,'files.upload_stylist') and (v_actor=v_task.stylist_id or v_override)
  when 'ai' then
   private.has_permission(v_actor,'files.upload_ai') and (v_actor=v_task.creator_id or v_override)
  when 'design' then
   private.has_permission(v_actor,'files.upload_design') and (v_actor=v_task.designer_id or v_override)
  when 'test_screenshot' then
   private.has_permission(v_actor,'files.upload_test') and (v_actor=v_task.created_by or v_override)
  else false end;
 if not v_allowed then
  raise exception 'Недостаточно прав для отмены загрузки' using errcode='42501';
 end if;
 if v_path is not null and (
   split_part(v_path,'/',1) <> p_task_id::text
   or split_part(v_path,'/',2) <> p_slot_id::text
   or split_part(v_path,'/',3) !~ '^[a-zA-Z0-9_.-]{1,130}$'
   or split_part(v_path,'/',4) <> ''
 ) then
  raise exception 'Некорректный путь файла' using errcode='22023';
 end if;
 -- If registration already completed, never remove the registered version.
 if v_path is not null and exists (
   select 1 from public.asset_versions av where av.storage_path=v_path
 ) then return jsonb_build_object('ok',false,'registered',true); end if;
 -- A new empty slot is no longer a reservation once cancelled.
 -- Existing slots (replacement uploads) retain their original versions.
 if not exists (select 1 from public.asset_versions av where av.slot_id=v_slot.id)
    and v_slot.current_version_id is null then
  update public.asset_slots set removed_at=coalesce(removed_at,now()),
     removed_by=coalesce(removed_by,v_actor)
   where id=v_slot.id;
 end if;
 return jsonb_build_object('ok',true,'path',v_path);
end;
$$;
revoke all on function public.local_cancel_asset_upload(text,uuid,uuid,text)
 from public,anon,authenticated;
grant execute on function public.local_cancel_asset_upload(text,uuid,uuid,text) to service_role;
