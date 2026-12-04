-- Implement future photo removal. This migration does not remove existing photos.
alter table public.asset_slots
 add column if not exists removed_at timestamptz,
 add column if not exists removed_by uuid references public.profiles(id),
 add column if not exists purge_token uuid,
 add column if not exists purge_started_at timestamptz,
 add column if not exists purge_requested_by uuid references public.profiles(id);
alter table public.asset_slots
 add constraint asset_slots_purge_consistency check (
 (purge_token is null and purge_started_at is null and purge_requested_by is null)
 or (purge_token is not null and purge_started_at is not null and purge_requested_by is not null)
 );

create or replace function public.asset_remove_prepare(p_task_id uuid,p_slot_id uuid)
returns jsonb language plpgsql security definer set search_path to ''
as $crm_removal$
declare
 t public.tasks%rowtype;
 s public.asset_slots%rowtype;
 uid uuid:=auth.uid();
 privileged boolean;
 allowed boolean;
 current_stage boolean;
 can_purge boolean;
 removal_token uuid;
 version_count integer;
begin
 select * into t from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then
  raise exception 'Заявка недоступна' using errcode='42501';
 end if;
 select * into s from public.asset_slots where id=p_slot_id and task_id=t.id for update;
 if not found then raise exception 'Фотография не найдена' using errcode='22023'; end if;
 privileged:=private.has_permission(uid,'workflow.override');
 allowed:=(
  (s.kind='manager_reference' and private.has_permission(uid,'files.upload_manager') and (uid=t.created_by or privileged))
  or (s.kind='stylist_reference' and private.has_permission(uid,'files.upload_stylist') and (t.stylist_id is null or t.stylist_id=uid or privileged))
  or (s.kind='ai' and private.has_permission(uid,'files.upload_ai') and (uid=t.creator_id or privileged))
  or (s.kind='design' and private.has_permission(uid,'files.upload_design') and (t.designer_id is null or t.designer_id=uid or privileged))
  or (s.kind='test_screenshot' and private.has_permission(uid,'files.upload_test') and (uid=t.created_by or privileged))
 );
 if not allowed then raise exception 'Недостаточно прав для удаления фотографии' using errcode='42501'; end if;
 if s.removed_at is not null then raise exception 'Фотография уже удалена' using errcode='40001'; end if;
 if s.current_version_id is null then raise exception 'Нет загруженной фотографии' using errcode='22023'; end if;
 select count(*) into version_count from public.asset_versions where slot_id=s.id;
 if s.purge_token is not null then
  if s.purge_requested_by is distinct from uid then
   raise exception 'Удаление уже выполняется' using errcode='40001';
  end if;
  return jsonb_build_object('mode','hard','token',s.purge_token,'paths',
    (select coalesce(jsonb_agg(v.storage_path order by v.version_number),'[]'::jsonb)
     from public.asset_versions v where v.slot_id=s.id));
 end if;
 current_stage:=case s.kind
  when 'manager_reference' then t.status='to_do'
  when 'stylist_reference' then t.status='stylist'
  when 'ai' then t.status in ('in_progress','rework')
  when 'design' then t.status in ('design','design_rework')
  when 'test_screenshot' then t.status='testing'
  else false end;
 can_purge:=current_stage and s.review_state='pending'
  and not exists(select 1 from public.review_rejections r
     where r.slot_id=s.id or r.version_id in(select id from public.asset_versions where slot_id=s.id))
  and (s.kind<>'ai' or t.current_cycle=0)
  and (s.kind<>'design' or t.design_cycle=0)
  and (s.kind<>'test_screenshot' or not exists(select 1 from public.test_results where task_id=t.id));
 if not can_purge then
  update public.asset_slots set removed_at=now(),removed_by=uid where id=s.id;
  insert into public.task_events(task_id,actor_id,action,details)
   values(t.id,uid,'asset_removed',jsonb_build_object(
    'slot_id',s.id,'kind',s.kind,'mode','soft','versions_preserved',version_count));
  return jsonb_build_object('mode','soft','ok',true);
 end if;
 removal_token:=gen_random_uuid();
 update public.asset_slots
 set purge_token=removal_token,purge_started_at=now(),purge_requested_by=uid
 where id=s.id;
 return jsonb_build_object('mode','hard','token',removal_token,'paths',
   (select coalesce(jsonb_agg(v.storage_path order by v.version_number),'[]'::jsonb)
    from public.asset_versions v where v.slot_id=s.id));
end $crm_removal$;

create or replace function public.asset_remove_finalize(p_task_id uuid,p_slot_id uuid,p_token uuid)
returns jsonb language plpgsql security definer set search_path to ''
as $crm_removal$
declare
 t public.tasks%rowtype;
 s public.asset_slots%rowtype;
 uid uuid:=auth.uid();
 version_count integer;
begin
 select * into t from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then
  raise exception 'Заявка недоступна' using errcode='42501';
 end if;
 select * into s from public.asset_slots where id=p_slot_id and task_id=p_task_id for update;
 if not found or s.removed_at is not null then
  raise exception 'Фотография уже удалена или не найдена' using errcode='40001';
 end if;
 if s.purge_token is distinct from p_token or s.purge_requested_by is distinct from uid then
  raise exception 'Не совпадает подтверждение удаления' using errcode='42501';
 end if;
 if exists(select 1 from public.asset_versions v join storage.objects o
     on o.bucket_id='task-assets' and o.name=v.storage_path where v.slot_id=s.id) then
  raise exception 'Файлы ещё не удалены из хранилища, повторите попытку' using errcode='40001';
 end if;
 if exists(select 1 from public.review_rejections where slot_id=s.id or version_id in
      (select id from public.asset_versions where slot_id=s.id)) then
  raise exception 'Фотография участвовала в согласовании: физическое удаление запрещено' using errcode='40001';
 end if;
 select count(*) into version_count from public.asset_versions where slot_id=s.id;
 update public.asset_slots set current_version_id=null, removed_at=now(),removed_by=uid,
   purge_token=null,purge_started_at=null,purge_requested_by=null where id=s.id;
 delete from public.asset_versions where slot_id=s.id;
 insert into public.task_events(task_id,actor_id,action,details)
  values(t.id,uid,'asset_removed',jsonb_build_object(
   'slot_id',s.id,'kind',s.kind,'mode','hard','purged_versions',version_count));
 return jsonb_build_object('mode','hard','ok',true);
end $crm_removal$;

revoke all on function public.asset_remove_prepare(uuid,uuid) from public,anon,authenticated;
revoke all on function public.asset_remove_finalize(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.asset_remove_prepare(uuid,uuid) to service_role;
grant execute on function public.asset_remove_finalize(uuid,uuid,uuid) to service_role;
CREATE OR REPLACE FUNCTION private.can_upload_asset(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.asset_slots s join public.tasks t on t.id=s.task_id
 where split_part(p_path,'/',1)=t.id::text and split_part(p_path,'/',2)=s.id::text
 and s.removed_at is null and s.purge_token is null
 and private.can_view_task(t.id) and (
 (s.kind='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled'))
 or (s.kind='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id is null or t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist')
 or (s.kind='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('in_progress','rework'))
 or (s.kind='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id is null or t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('design','design_rework'))
 or (s.kind='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
 ))
$function$;
CREATE OR REPLACE FUNCTION public.asset_command(p_task_id uuid, p_command text, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 declare t public.tasks%rowtype; s public.asset_slots%rowtype; k text; v int; vid uuid; path text; fname text; mime text;
 begin
 select * into t from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then raise exception 'Not allowed'; end if;
 if p_command='create_slot' then
 k:=p_payload->>'kind';
 if not (
 (k='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled'))
 or (k='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id is null or t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist')
 or (k='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('in_progress','rework'))
 or (k='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id is null or t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('design','design_rework'))
 or (k='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
 ) then raise exception 'Not permitted for this file kind/stage'; end if;
 insert into public.asset_slots(task_id,kind,slot_number)
 values(p_task_id,k,(select coalesce(max(slot_number),0)+1 from public.asset_slots where task_id=p_task_id and kind=k))
 returning * into s;
 return jsonb_build_object('slot_id',s.id,'version_number',1);
 elsif p_command='add_version' then
 select * into s from public.asset_slots where id=(p_payload->>'slot_id')::uuid and task_id=p_task_id for update;
 if not found then raise exception 'Invalid slot'; end if;
 if s.removed_at is not null or s.purge_token is not null then
  raise exception 'Материал удалён или удаляется' using errcode='40001';
 end if;
 k:=s.kind;
 if not (
 (k='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled'))
 or (k='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id is null or t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist')
 or (k='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('in_progress','rework') and (s.current_version_id is null or s.review_state='rejected'))
 or (k='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id is null or t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('design','design_rework'))
 or (k='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
 ) then raise exception 'Not permitted to version this slot'; end if;
 path:=p_payload->>'storage_path'; fname:=p_payload->>'filename'; mime:=p_payload->>'mime_type';
 if path is null or split_part(path,'/',1)<>p_task_id::text or split_part(path,'/',2)<>s.id::text or fname is null or mime not like 'image/%' then raise exception 'Invalid path or type'; end if;
 if not exists(select 1 from storage.objects where bucket_id='task-assets' and name=path ) then raise exception 'Upload not found'; end if;
 select coalesce(max(version_number),0)+1 into v from public.asset_versions where slot_id=s.id;
 insert into public.asset_versions(slot_id,version_number,storage_path,filename,mime_type,created_by)
 values(s.id,v,path,fname,mime,auth.uid()) returning id into vid;
 update public.asset_slots set current_version_id=vid,review_state='pending' where id=s.id;
 insert into public.task_events(task_id,actor_id,action,details) values(p_task_id,auth.uid(),'asset_version',jsonb_build_object('slot_id',s.id,'kind',k,'version',v));
 return jsonb_build_object('slot_id',s.id,'version_id',vid,'version_number',v);
 end if;
 raise exception 'Unsupported asset command';
 end $function$;
CREATE OR REPLACE FUNCTION private.recount_task_photos(p_task_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 update public.tasks t
 set photo_count=coalesce((
      select count(*)::integer from public.asset_slots s
      where s.task_id=p_task_id and s.current_version_id is not null and s.removed_at is null
     ),0),
     ai_photo_count=coalesce((
      select count(*)::integer from public.asset_slots s
      where s.task_id=p_task_id and s.kind='ai' and s.current_version_id is not null and s.removed_at is null
     ),0)
 where t.id=p_task_id;
end;
$function$;
drop trigger if exists refresh_task_photo_count on public.asset_slots;
create trigger refresh_task_photo_count
 after insert or delete or update of current_version_id,task_id,removed_at
 on public.asset_slots for each row execute function private.refresh_task_photo_count();
CREATE OR REPLACE FUNCTION public.task_transition(p_type text, p_task_id uuid, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 uid uuid:=auth.uid(); role_name text; t public.tasks%rowtype; c public.categories%rowtype;
 newly public.tasks%rowtype; selected_ids uuid[]; selected_count integer; image_count integer;
 missing_count integer; pending_stylist boolean; target uuid; target_status text; reason text; stage text; s public.asset_slots%rowtype;
begin
 if uid is null then raise exception 'Authentication required'; end if;
 role_name:=private.user_role(uid);
 if role_name='pending' then raise exception 'Role not assigned'; end if;
 if p_type='create' then
  if not private.has_permission(uid,'tasks.create') then raise exception 'Not allowed to create'; end if;
  select * into c from public.categories where id=(p_payload->>'category_id')::uuid and active and deleted_at is null for share;
  if not found then raise exception 'Category not available'; end if;
  if nullif(btrim(p_payload->>'ld_article'),'') is null then raise exception 'LD article required'; end if;
  insert into public.tasks(category_id,product_url,ld_article,description,requested_photos,source_url,priority,created_by,deadline_at)
  values(c.id,coalesce(p_payload->>'product_url',''),btrim(p_payload->>'ld_article'),coalesce(p_payload->>'description',''),
   coalesce((p_payload->>'requested_photos')::integer,9),coalesce(p_payload->>'source_url',''),
   coalesce(p_payload->>'priority','Medium'),uid,now()+make_interval(days=>c.deadline_days))
  returning * into newly;
  insert into public.task_events(task_id,actor_id,action,details) values(newly.id,uid,'created',jsonb_build_object('category',c.name,'deadline_days',c.deadline_days));
  return jsonb_build_object('task',to_jsonb(newly));
 end if;
 if p_type<>'action' then raise exception 'Invalid command type'; end if;
 select * into t from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then raise exception 'Not found or forbidden'; end if;
 if p_action in ('update','deadline','change_status') and
    (p_payload->>'expected_version')::integer is distinct from t.version
 then raise exception 'Version conflict: reload task before editing' using errcode='40001'; end if;
 -- A role with status override may reopen completed or cancelled tasks.
 if t.status in ('completed','cancelled') and p_action<>'change_status'
 then raise exception 'Task is closed'; end if;
 stage:=t.status;
 case p_action
 when 'change_status' then
  if not private.has_permission(uid,'tasks.status_override')
  then raise exception 'Нет разрешения на произвольную смену статуса'
   using errcode='42501'; end if;
  target_status:=nullif(btrim(p_payload->>'status'),'');
  if target_status is null or target_status not in (
   'to_do','in_progress','stylist','review','rework','ready',
   'testing','design','design_review','design_rework','completed','cancelled'
  ) then raise exception 'Недопустимый статус заявки' using errcode='22023'; end if;
  if target_status=t.status then raise exception 'Заявка уже находится в выбранном статусе'; end if;
  -- The user explicitly bypasses process transitions; never fabricate
  -- approvals, test results, images or role assignments.
  -- Update completion and AI-approval markers to avoid reporting reopened
  -- tasks as finished or approved prematurely.
  update public.tasks
   set status=target_status,
       completed_at=case when target_status='completed' then now() else null end,
       ai_approved_at=case when target_status in
        ('to_do','in_progress','stylist','review','rework') then null
        else ai_approved_at end,
       stylist_required=case when target_status='stylist' then true else stylist_required end
   where id=t.id;
 when 'claim' then
  if not private.has_permission(uid,'tasks.claim') or t.status<>'to_do' or t.creator_id is not null then raise exception 'Cannot claim'; end if;
  update public.tasks set creator_id=uid,status='in_progress' where id=t.id;
 when 'set_stylist' then
  -- Allow an AI creator to request styling at the moment they accept a task.
  -- Both claim and styling permissions are required for an unassigned task.
  if not private.has_permission(uid,'styling.request') or t.current_cycle<>0
    or not (
     (t.status='in_progress' and
       (uid=t.creator_id or private.has_permission(uid,'workflow.override')))
     or
     (t.status='to_do' and (
       uid=t.creator_id or private.has_permission(uid,'workflow.override') or
       (t.creator_id is null and private.has_permission(uid,'tasks.claim'))
     ))
    )
  then raise exception 'Cannot choose stylist'; end if;
  -- An intake drag to Stylist must never silently redirect to In Progress.
  if t.status='to_do' and not coalesce((p_payload->>'required')::boolean,false)
  then raise exception 'Stylist is required when accepting directly into styling'; end if;
  if coalesce((p_payload->>'required')::boolean,false) then
   target:=(p_payload->>'stylist_id')::uuid;
   if target is not null and not private.has_permission(target,'styling.finish') then raise exception 'Invalid stylist'; end if;
   update public.tasks set
    creator_id=case when t.status='to_do' and t.creator_id is null then uid else t.creator_id end,
    stylist_required=true,stylist_id=target,status='stylist'
   where id=t.id;
  else update public.tasks set stylist_required=false,status='in_progress' where id=t.id; end if;
 when 'finish_stylist' then
  if not private.has_permission(uid,'styling.finish') or t.status<>'stylist' or (t.stylist_id is not null and t.stylist_id<>uid and not private.has_permission(uid,'workflow.override')) then raise exception 'Cannot finish styling'; end if;
  update public.tasks set status='in_progress',stylist_id=case when t.stylist_id is null then uid else t.stylist_id end where id=t.id;
 when 'submit_ai' then
  if (not private.has_permission(uid,'ai.submit') or not (uid=t.creator_id or private.has_permission(uid,'workflow.override'))) or t.status not in ('in_progress','rework') then raise exception 'Cannot submit AI'; end if;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 or missing_count>0 then raise exception 'Missing AI images or replacements'; end if;
  update public.tasks set status='review',current_cycle=t.current_cycle+1,stylist_reviewed_cycle=null where id=t.id;
 when 'stylist_review' then
  if not private.has_permission(uid,'styling.review') or t.status<>'review' then raise exception 'Cannot review style'; end if;
  if t.stylist_id is not null and uid<>t.stylist_id and not private.has_permission(uid,'workflow.override') then raise exception 'Not assigned stylist'; end if;
  update public.tasks set stylist_reviewed_cycle=t.current_cycle where id=t.id;
 when 'reject_ai' then
  if not private.has_permission(uid,'ai.reject') or t.status<>'review' then raise exception 'Not allowed to reject'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),'');
  if reason is null then raise exception 'Rejection reason required'; end if;
  select array_agg(distinct z::uuid) into selected_ids from jsonb_array_elements_text(coalesce(p_payload->'slot_ids','[]'::jsonb)) z;
  if selected_ids is null or cardinality(selected_ids)=0 then raise exception 'Select images to reject'; end if;
  select count(*) into selected_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and id=any(selected_ids) and current_version_id is not null;
  if selected_count<>cardinality(selected_ids) then raise exception 'Invalid selected image'; end if;
  for s in select * from public.asset_slots where id=any(selected_ids) and removed_at is null loop
   insert into public.review_rejections(task_id,slot_id,version_id,cycle,stage,creator_id,reason,comment,reviewer_id)
   values(t.id,s.id,s.current_version_id,t.current_cycle,'ai',t.creator_id,reason,coalesce(p_payload->>'comment',''),uid);
  end loop;
  update public.asset_slots set review_state='rejected' where id=any(selected_ids) and removed_at is null;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='ai' and removed_at is null and id<>all(selected_ids) and current_version_id is not null;
  update public.tasks set status='rework' where id=t.id;
 when 'approve_ai' then
  if not private.has_permission(uid,'ai.approve') or t.status<>'review' then raise exception 'Not allowed to approve AI'; end if;
  if t.stylist_required and t.stylist_reviewed_cycle is distinct from t.current_cycle then
   reason:=nullif(btrim(p_payload->>'bypass_reason'),'');
   if reason is null then raise exception 'Stylist conclusion absent: bypass reason required'; end if;
   insert into public.task_events(task_id,actor_id,action,details) values(t.id,uid,'stylist_bypass',jsonb_build_object('reason',reason,'cycle',t.current_cycle));
  end if;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 or missing_count>0 then raise exception 'AI image set incomplete'; end if;
  select * into c from public.categories where id=t.category_id;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  update public.tasks set ai_approved_at=now(),status=case when c.route='design' then 'design' else 'ready' end,stylist_bypass_reason=reason where id=t.id;
 when 'start_test' then
  if (not private.has_permission(uid,'testing.start') or not (uid=t.created_by or private.has_permission(uid,'workflow.override'))) or t.status<>'ready' then raise exception 'Cannot start test'; end if;
  update public.tasks set status='testing' where id=t.id;
 when 'finish_test' then
  if (not private.has_permission(uid,'testing.finish') or not (uid=t.created_by or private.has_permission(uid,'workflow.override'))) or t.status<>'testing' then raise exception 'Cannot finish test'; end if;
  if (p_payload->>'ctr_best')::numeric < (p_payload->>'ctr_worst')::numeric then raise exception 'CTR best must be >= worst'; end if;
  insert into public.test_results(task_id,ctr_best,ctr_worst,used_main,notes)
  values(t.id,(p_payload->>'ctr_best')::numeric,(p_payload->>'ctr_worst')::numeric,(p_payload->>'used_main')::boolean,coalesce(p_payload->>'notes',''));
  update public.tasks set status='completed',completed_at=now() where id=t.id;
 when 'assign' then
  if not private.has_permission(uid,'tasks.assign') then raise exception 'Not allowed to assign'; end if;
  if p_payload ? 'creator_id' then
   target:=(p_payload->>'creator_id')::uuid;
   if not private.has_permission(target,'tasks.claim') then raise exception 'Invalid creator'; end if;
   update public.tasks set creator_id=target,status=case when t.status='to_do' then 'in_progress' else t.status end where id=t.id;
  end if;
  if p_payload ? 'designer_id' then
   target:=(p_payload->>'designer_id')::uuid;
   if not private.has_permission(target,'design.submit') then raise exception 'Invalid designer'; end if;
   update public.tasks set designer_id=target where id=t.id;
  end if;
 when 'submit_design' then
  if not private.has_permission(uid,'design.submit') or t.status not in ('design','design_rework') then raise exception 'Cannot submit design'; end if;
  if t.designer_id is not null and t.designer_id<>uid and not private.has_permission(uid,'workflow.override') then raise exception 'Not assigned'; end if;
  if nullif(btrim(p_payload->>'canva_url'),'') is null and not exists(select 1 from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null) then raise exception 'Canva URL or design file required'; end if;
  insert into public.design_submissions(task_id,cycle,canva_url,notes)
   values(t.id,t.design_cycle+1,coalesce(p_payload->>'canva_url',''),coalesce(p_payload->>'notes',''));
  update public.tasks set status='design_review',design_cycle=t.design_cycle+1,
   designer_id=coalesce(t.designer_id,case when private.has_permission(uid,'design.submit') then uid else null end) where id=t.id;
 when 'approve_design' then
  if not private.has_permission(uid,'design.approve') or t.status<>'design_review' then raise exception 'Cannot approve design'; end if;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='design' and removed_at is null;
  update public.tasks set status='completed',completed_at=now() where id=t.id;
 when 'reject_design' then
  if not private.has_permission(uid,'design.reject') or t.status<>'design_review' then raise exception 'Cannot reject design'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),''); if reason is null then raise exception 'Reason required'; end if;
  select array_agg(distinct z::uuid) into selected_ids from jsonb_array_elements_text(coalesce(p_payload->'slot_ids','[]'::jsonb)) z;
  if selected_ids is null then
   select array_agg(id) into selected_ids from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null;
  end if;
  if selected_ids is not null then
   if (select count(*) from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and id=any(selected_ids))<>cardinality(selected_ids) then raise exception 'Invalid image selection'; end if;
   for s in select * from public.asset_slots where id=any(selected_ids) and removed_at is null loop
    insert into public.review_rejections(task_id,slot_id,version_id,cycle,stage,creator_id,reason,comment,reviewer_id)
     values(t.id,s.id,s.current_version_id,t.design_cycle,'design',t.designer_id,reason,coalesce(p_payload->>'comment',''),uid);
   end loop;
   update public.asset_slots set review_state='rejected' where id=any(selected_ids) and removed_at is null;
  else
   insert into public.review_rejections(task_id,slot_id,version_id,cycle,stage,creator_id,reason,comment,reviewer_id)
    values(t.id,null,null,t.design_cycle,'design',t.designer_id,reason,coalesce(p_payload->>'comment',''),uid);
  end if;
  update public.tasks set status='design_rework' where id=t.id;
 when 'update' then
  if not (private.has_permission(uid,'tasks.edit_all') or (private.has_permission(uid,'tasks.edit_own') and t.created_by=uid)) then raise exception 'Cannot edit'; end if;
  update public.tasks set
   product_url=coalesce(p_payload->>'product_url',t.product_url),
   ld_article=coalesce(p_payload->>'ld_article',t.ld_article),
   description=coalesce(p_payload->>'description',t.description),
   requested_photos=coalesce((p_payload->>'requested_photos')::integer,t.requested_photos),
   source_url=coalesce(p_payload->>'source_url',t.source_url),
   priority=coalesce(p_payload->>'priority',t.priority) where id=t.id;
 when 'deadline' then
  if not private.has_permission(uid,'tasks.deadline') then raise exception 'Not allowed to change deadline'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),'');
  if reason is null then raise exception 'Deadline change reason required'; end if;
  update public.tasks set deadline_at=(p_payload->>'deadline_at')::timestamptz where id=t.id;
 when 'cancel' then
  if not (private.has_permission(uid,'tasks.cancel_all') or (private.has_permission(uid,'tasks.cancel_own') and uid=t.created_by)) then raise exception 'Not allowed'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),'');if reason is null then raise exception 'Cancellation reason required';end if;
  update public.tasks set status='cancelled' where id=t.id;
 else raise exception 'Unsupported action %',p_action;
 end case;
 update public.tasks set version=version+1,updated_at=now() where id=t.id returning * into newly;
 insert into public.task_events(task_id,actor_id,action,details)
 values(t.id,uid,p_action,jsonb_build_object('before',to_jsonb(t),'after',to_jsonb(newly),'payload',coalesce(p_payload,'{}'::jsonb)));
 return jsonb_build_object('task',to_jsonb(newly));
end $function$;
CREATE OR REPLACE FUNCTION public.local_gateway(p_token text, p_op text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid; requested_task_id uuid; cid uuid; record_id uuid; role_result jsonb;
begin
 uid:=private.local_actor(p_token);
 if uid is null then raise exception 'Сессия истекла или доступ отключён' using errcode='28000'; end if;
 -- Set a scoped identity for legacy business procedures and policies in this transaction.
 perform set_config('request.jwt.claim.sub',uid::text,true);
 if p_op='me' then
  return (select to_jsonb(p)||jsonb_build_object('login',u.login,
   'permissions',case when p.role='superuser' then '["*"]'::jsonb else
   (select coalesce(jsonb_agg(rp.permission_key),'[]'::jsonb) from public.app_role_permissions rp where rp.role_slug=p.role) end)
  from public.profiles p join public.app_users u on u.id=p.id where p.id=uid);
 elsif p_op='profiles' then
  if not(private.has_permission(uid,'staff.view') or private.has_permission(uid,'employees.manage') or private.has_permission(uid,'employees.manage_sales')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('login',u.login) order by p.full_name),'[]'::jsonb)
   from public.profiles p join public.app_users u on u.id=p.id);
 elsif p_op='categories' then
  if not private.has_permission(uid,'categories.view') then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.name),'[]'::jsonb) from public.categories c where c.deleted_at is null);
 elsif p_op='tasks' then
  return (select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object(
   'category',to_jsonb(c),'initiator',to_jsonb(ip),'creator',to_jsonb(cp),
   'stylist',to_jsonb(sp),'designer',to_jsonb(dp)) order by t.number desc),'[]'::jsonb)
  from (select * from public.tasks t where private.can_view_task(t.id) order by t.number desc limit 2000) t
  left join public.categories c on c.id=t.category_id
  left join public.profiles ip on ip.id=t.created_by
  left join public.profiles cp on cp.id=t.creator_id
  left join public.profiles sp on sp.id=t.stylist_id
  left join public.profiles dp on dp.id=t.designer_id);
 elsif p_op='task' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Заявка недоступна';end if;
  return (select to_jsonb(t)||jsonb_build_object(
   'category',to_jsonb(c),'initiator',to_jsonb(ip),'creator',to_jsonb(cp),
   'stylist',to_jsonb(sp),'designer',to_jsonb(dp))
  from public.tasks t left join public.categories c on c.id=t.category_id
  left join public.profiles ip on ip.id=t.created_by
  left join public.profiles cp on cp.id=t.creator_id
  left join public.profiles sp on sp.id=t.stylist_id
  left join public.profiles dp on dp.id=t.designer_id where t.id=requested_task_id);
 elsif p_op='slots' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return (select coalesce(jsonb_agg(to_jsonb(s) order by s.kind,s.slot_number),'[]'::jsonb) from public.asset_slots s where s.task_id=requested_task_id and s.removed_at is null and private.can_view_slot(s.id));
 elsif p_op='versions' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return (select coalesce(jsonb_agg(to_jsonb(v) order by v.version_number desc),'[]'::jsonb)
  from public.asset_versions v join public.asset_slots s on s.id=v.slot_id
  where s.task_id=requested_task_id and s.removed_at is null and private.can_view_slot(s.id) and (
   s.current_version_id=v.id or
   (private.has_permission(uid,'files.view_internal') and private.has_permission(uid,'files.view_versions'))));
 elsif p_op='events' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not(private.can_view_task(requested_task_id) and private.has_permission(uid,'history.view')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at desc),'[]'::jsonb) from public.task_events e where e.task_id=requested_task_id);
 elsif p_op='rejections' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb)
   from public.review_rejections r where r.task_id=requested_task_id and (
   private.has_permission(uid,'analytics.rejections') or
   (private.has_permission(uid,'review.view') and (r.creator_id=uid or r.reviewer_id=uid))));
 elsif p_op='rejections_between' then
  if not private.has_permission(uid,'analytics.rejections') then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb)
  from (select * from public.review_rejections r where
   r.created_at >= (p_data->>'from')::timestamptz and r.created_at < (p_data->>'to')::timestamptz
   and private.can_view_task(r.task_id) order by r.created_at desc limit 5000) r);
 elsif p_op='test_results' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb) from public.test_results r where r.task_id=requested_task_id);
 elsif p_op='design_submissions' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Недостаточно прав';end if;
  if not (private.has_permission(uid,'files.view_internal') or private.has_permission(uid,'files.view_design')
   or exists(select 1 from public.tasks t where t.id=requested_task_id and t.status='completed')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(d) order by d.created_at desc),'[]'::jsonb) from public.design_submissions d where d.task_id=requested_task_id);
 elsif p_op='comments' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not (private.can_view_task(requested_task_id) and private.has_permission(uid,'comments.view')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at asc),'[]'::jsonb) from public.task_comments c where c.task_id=requested_task_id);
 elsif p_op='add_comment' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not (private.can_view_task(requested_task_id) and private.has_permission(uid,'comments.write') and
   exists(select 1 from public.tasks t where t.id=requested_task_id and t.status not in ('completed','cancelled'))) then raise exception 'Недостаточно прав';end if;
  insert into public.task_comments(task_id,author_id,body) values(requested_task_id,uid,p_data->>'body') returning id into record_id;
  return jsonb_build_object('id',record_id);
 elsif p_op='task_command' then
  requested_task_id:=nullif(p_data->>'task_id','')::uuid;
  return public.task_transition(p_data->>'type',requested_task_id,p_data->>'action',coalesce(p_data->'payload','{}'::jsonb));
 elsif p_op='asset_command' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return public.asset_command(requested_task_id,p_data->>'command',coalesce(p_data->'payload','{}'::jsonb));
 elsif p_op='asset_remove_prepare' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return public.asset_remove_prepare(requested_task_id,(p_data->>'slot_id')::uuid);
 elsif p_op='asset_remove_finalize' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return public.asset_remove_finalize(requested_task_id,(p_data->>'slot_id')::uuid,(p_data->>'token')::uuid);
 elsif p_op='asset_allowed' then
  if p_data->>'mode'='read' then
   return jsonb_build_object('ok',private.can_read_asset(p_data->>'path'));
  elsif p_data->>'mode'='upload' then
   return jsonb_build_object('ok',private.can_upload_asset(p_data->>'path'));
  end if;
  raise exception 'Unknown asset mode';
 elsif p_op='manage_employee' then
  perform public.manage_employee((p_data->>'user_id')::uuid,p_data->>'role',(p_data->>'active')::boolean);
  return jsonb_build_object('ok',true);
 elsif p_op='manage_role' then
  role_result:=public.manage_role(p_data->>'action',p_data->>'slug',p_data->>'name',
    p_data->>'description',(select coalesce(array_agg(x),array[]::text[]) from jsonb_array_elements_text(coalesce(p_data->'permissions','[]'::jsonb)) x),
    coalesce((p_data->>'active')::boolean,true));
  -- The role manager above checks that the active actor is Superuser.
  -- Persist the board layout in this same transaction so either both settings save or neither does.
  if p_data->>'action' in ('create','update') and p_data ? 'kanban_columns' then
   if jsonb_typeof(p_data->'kanban_columns') is distinct from 'array'
     or jsonb_array_length(p_data->'kanban_columns') not between 1 and 12
     or exists (
      select 1 from jsonb_array_elements_text(p_data->'kanban_columns') as picked(status)
      where picked.status not in ('to_do','stylist','in_progress','review','rework','ready',
        'testing','design','design_review','design_rework','completed','cancelled')
     ) or (
       select count(*) <> count(distinct picked.status)
       from jsonb_array_elements_text(p_data->'kanban_columns') as picked(status)
     )
   then raise exception 'Выберите от 1 до 12 разных этапов Kanban'; end if;
   update public.app_roles set kanban_columns=(
    select array_agg(picked.status order by picked.position)
    from jsonb_array_elements_text(p_data->'kanban_columns') with ordinality as picked(status,position)
   ) where slug=p_data->>'slug';
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role.kanban_columns',p_data->>'slug',
      jsonb_build_object('kanban_columns',p_data->'kanban_columns'));
  end if;
  if p_data->>'action' in ('create','update') and p_data ? 'role_category_id' then
   cid:=nullif(p_data->>'role_category_id','')::uuid;
   update public.app_roles set role_category_id=cid where slug=p_data->>'slug';
   if not found then raise exception 'Роль не найдена'; end if;
  end if;
  return role_result;
 elsif p_op='role_categories' then
  if private.user_role(uid)<>'superuser' then raise exception 'Недостаточно прав на просмотр категорий ролей'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(rc) order by rc.sort_order,rc.created_at,rc.id),'[]'::jsonb) from public.role_categories rc);
 elsif p_op='role_category_manage' then
  if private.user_role(uid)<>'superuser' then raise exception 'Только Superuser может управлять категориями ролей'; end if;
  if p_data->>'action'='create' then
   lock table public.role_categories in share row exclusive mode;
   insert into public.role_categories(name,sort_order)
   values(btrim(p_data->>'name'),coalesce((select max(sort_order)+1 from public.role_categories),0))
   returning id into cid;
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role_category.created',cid::text,jsonb_build_object('name',btrim(p_data->>'name')));
   return jsonb_build_object('id',cid);
  elsif p_data->>'action'='rename' then
   cid:=(p_data->>'id')::uuid;
   update public.role_categories set name=btrim(p_data->>'name') where id=cid;
   if not found then raise exception 'Категория ролей не найдена'; end if;
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role_category.renamed',cid::text,jsonb_build_object('name',btrim(p_data->>'name')));
   return jsonb_build_object('id',cid);
  elsif p_data->>'action'='delete' then
   cid:=(p_data->>'id')::uuid;
   delete from public.role_categories where id=cid;
   if not found then raise exception 'Категория ролей не найдена'; end if;
   insert into public.role_audit(actor_id,action,subject)
    values(uid,'role_category.deleted',cid::text);
   return jsonb_build_object('ok',true);
  elsif p_data->>'action'='reorder' then
   -- Accept a complete permutation of existing categories, not arbitrary positions.
   -- Lock serializes simultaneous reorder/create/delete requests.
   lock table public.role_categories in share row exclusive mode;
   if jsonb_typeof(p_data->'ids') is distinct from 'array' then
    raise exception 'Неверный список категорий для сортировки';
   end if;
   if exists (
    select 1 from jsonb_array_elements(p_data->'ids') el(value)
    where jsonb_typeof(el.value) <> 'string'
   ) then
    raise exception 'Неверные идентификаторы категорий';
   end if;
   if jsonb_array_length(p_data->'ids')<>(select count(*) from public.role_categories)
     or (select count(distinct val.id) from jsonb_array_elements_text(p_data->'ids') val(id))
       <>jsonb_array_length(p_data->'ids')
     or exists (
      select 1 from jsonb_array_elements_text(p_data->'ids') val(id)
      where not exists(select 1 from public.role_categories cat where cat.id=val.id::uuid)
     )
   then
    raise exception 'Список категорий изменился: обновите страницу и повторите';
   end if;
   update public.role_categories rc
     set sort_order=ord.position::integer-1
     from jsonb_array_elements_text(p_data->'ids') with ordinality as ord(id,position)
     where rc.id=ord.id::uuid;
   insert into public.role_audit(actor_id,action,subject,detail)
     values(uid,'role_category.reordered','categories',
       jsonb_build_object('ids',p_data->'ids'));
   return jsonb_build_object('ok',true);
  elsif p_data->>'action'='move' then
   if p_data->>'role_slug' in ('superuser','pending') then raise exception 'Системная роль защищена'; end if;
   cid:=nullif(p_data->>'id','')::uuid;
   update public.app_roles set role_category_id=cid where slug=p_data->>'role_slug';
   if not found then raise exception 'Роль не найдена'; end if;
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role.category_moved',p_data->>'role_slug',jsonb_build_object('role_category_id',cid));
   return jsonb_build_object('ok',true);
  end if;
  raise exception 'Неподдерживаемое действие категории роли';
 elsif p_op='roles' then
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.name),'[]'::jsonb) from public.app_roles r);
 elsif p_op='permissions' then
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.group_name,r.label),'[]'::jsonb) from public.app_permissions r);
 elsif p_op='role_grants' then
  return (select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from public.app_role_permissions r);
 elsif p_op='role_audit' then
  if private.user_role(uid)<>'superuser' then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb)
    from (select * from public.role_audit order by created_at desc limit 15) r);
 elsif p_op='category_save' then
  if not private.has_permission(uid,'categories.manage') then raise exception 'Недостаточно прав';end if;
  cid:=nullif(p_data->>'id','')::uuid;
  if cid is null then
   insert into public.categories(name,description,instructions,deadline_days,route,active)
   values(p_data->>'name',coalesce(p_data->>'description',''),coalesce(p_data->>'instructions',''),
   coalesce((p_data->>'deadline_days')::integer,2),p_data->>'route',coalesce((p_data->>'active')::boolean,true))
   returning id into cid;
  else
   update public.categories set name=p_data->>'name',description=coalesce(p_data->>'description',''),
    instructions=coalesce(p_data->>'instructions',''),
    deadline_days=coalesce((p_data->>'deadline_days')::integer,2),
    route=p_data->>'route',active=coalesce((p_data->>'active')::boolean,true) where id=cid and deleted_at is null;
   if not found then raise exception 'Категория не найдена';end if;
  end if;
  return jsonb_build_object('id',cid);
 elsif p_op='category_delete' then
   if not private.has_permission(uid,'categories.manage') then
    raise exception 'Недостаточно прав для удаления категории' using errcode='42501';
   end if;
   cid:=nullif(p_data->>'id','')::uuid;
   if cid is null then raise exception 'Не указан идентификатор категории'; end if;
   -- Archive instead of deleting: existing tasks keep their foreign keys.
   update public.categories
      set deleted_at=now(), active=false
    where id=cid and deleted_at is null;
   if not found then raise exception 'Категория не найдена или уже удалена'; end if;
   return jsonb_build_object('ok',true);
 elsif p_op='staff_create' then
  if not (private.has_permission(uid,'employees.manage') or private.has_permission(uid,'employees.manage_sales'))
    then raise exception 'Недостаточно прав';end if;
  record_id:=private.issue_local_account(lower(btrim(p_data->>'login')),p_data->>'password',
    p_data->>'full_name',coalesce(p_data->>'telegram',''));
  if p_data ? 'role' and nullif(p_data->>'role','') is not null then
   perform public.manage_employee(record_id,p_data->>'role',true);
  end if;
  insert into public.role_audit(actor_id,action,subject,detail)
   values(uid,'employee.created',record_id::text,jsonb_build_object('login',lower(p_data->>'login')));
  return jsonb_build_object('id',record_id);
 elsif p_op='reset_password' then
  if private.user_role(uid)<>'superuser' then raise exception 'Только Superuser может сбрасывать чужие пароли'; end if;
  record_id:=(p_data->>'user_id')::uuid;
  if length(coalesce(p_data->>'new_password','')) not between 10 and 256 then raise exception 'Пароль должен содержать от 10 до 256 символов'; end if;
  update public.app_users set password_hash=extensions.crypt(
   encode(extensions.digest(p_data->>'new_password','sha256'),'hex'),extensions.gen_salt('bf',12)),
   password_changed_at=now(),failed_logins=0,locked_until=null
   where id=record_id;
  if not found then raise exception 'Сотрудник не найден';end if;
  update private.app_sessions set revoked_at=now() where user_id=record_id;
  insert into public.role_audit(actor_id,action,subject) values(uid,'employee.password_reset',record_id::text);
  return jsonb_build_object('ok',true);
 elsif p_op='change_password' then
  if length(coalesce(p_data->>'new_password','')) not between 10 and 256 then raise exception 'Пароль должен содержать от 10 до 256 символов';end if;
  if not exists(select 1 from public.app_users u where u.id=uid and
    u.password_hash=extensions.crypt(encode(extensions.digest(coalesce(p_data->>'old_password',''),'sha256'),'hex'),u.password_hash)) then raise exception 'Неверный текущий пароль';end if;
  update public.app_users set password_hash=extensions.crypt(encode(extensions.digest(p_data->>'new_password','sha256'),'hex'),extensions.gen_salt('bf',12)),
   password_changed_at=now() where id=uid;
  update private.app_sessions set revoked_at=now() where user_id=uid and token_digest<>encode(extensions.digest(p_token,'sha256'),'hex');
  return jsonb_build_object('ok',true);
 else
  raise exception 'Unsupported API operation';
 end if;
end $function$;
