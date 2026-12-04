-- CRM RBAC: manager handoff, employee role delegation, scoped task queues.
CREATE OR REPLACE FUNCTION private.can_view_task(p_task uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists (
  select 1
  from public.tasks t
  join public.profiles viewer on viewer.id=auth.uid() and viewer.active
  join public.app_roles role_settings on role_settings.slug=viewer.role and role_settings.active
  where t.id=p_task
   -- A Superuser always sees all workflow stages.
   and (viewer.role='superuser' or t.status=any(role_settings.kanban_columns)
    or (private.has_permission(auth.uid(),'tasks.view_own') and auth.uid() in (t.created_by,coalesce(t.manager_id,t.created_by),t.creator_id,t.stylist_id,t.designer_id)))
   -- The same role-selected columns control readable stages, never a replacement
   -- for the original view_all, view_own and view_design permissions.
   and (
    private.has_permission(auth.uid(),'tasks.view_all')
    or (private.has_permission(auth.uid(),'tasks.view_own')
        and auth.uid() in (t.created_by,coalesce(t.manager_id,t.created_by),t.creator_id,t.stylist_id,t.designer_id))
    or (private.has_permission(auth.uid(),'tasks.view_queue') and (
      (t.status='to_do' and t.creator_id is null and private.has_permission(auth.uid(),'tasks.claim'))
      or (t.status='stylist' and t.stylist_id is null and private.has_permission(auth.uid(),'styling.claim'))
      or (t.status='design' and t.designer_id is null and private.has_permission(auth.uid(),'design.claim'))))
    or (private.has_permission(auth.uid(),'tasks.view_design')
        and t.ai_approved_at is not null
        and exists (select 1 from public.categories c where c.id=t.category_id and c.route='design')
        and (t.designer_id is null or t.designer_id=auth.uid()))
   )
 )
$function$;

CREATE OR REPLACE FUNCTION public.manage_employee(p_user_id uuid, p_role text, p_active boolean DEFAULT true)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=auth.uid(); caller text; old_role text;
begin
 caller:=private.user_role(actor);
 if actor is null or not (private.has_permission(actor,'employees.manage')
    or private.has_permission(actor,'employees.manage_sales')) then raise exception 'Forbidden'; end if;
 if not exists(select 1 from public.app_roles where slug=p_role and active) then raise exception 'Unknown or disabled role'; end if;
 select role into old_role from public.profiles where id=p_user_id for update;
 if not found then raise exception 'Employee not found'; end if;
 if caller<>'superuser' and (p_role='superuser' or old_role='superuser') then raise exception 'Protected superuser'; end if;
 if caller<>'superuser' and p_user_id=actor then raise exception 'Cannot change your own role'; end if;
 -- Sales management can assign only subordinate sales_manager or pending,
 -- regardless of specialist grants in the target role.
 if caller<>'superuser' and not private.has_permission(actor,'employees.manage') then
  if not private.has_permission(actor,'employees.manage_sales')
   or p_role not in ('pending','sales_manager')
   or old_role not in ('pending','sales_manager') then
   raise exception 'Только роли менеджеров продаж' using errcode='42501';
  end if;
 elsif caller<>'superuser' and exists(
  select 1 from public.app_role_permissions granted
  where granted.role_slug=p_role and not private.has_permission(actor,granted.permission_key)
 ) then raise exception 'Cannot assign permissions you do not possess'; end if;
 if old_role='superuser' and (p_role<>'superuser' or not p_active) then
  perform pg_advisory_xact_lock(719204, 1);
  if (select count(*) from public.profiles where role='superuser' and active)<=1 then raise exception 'Cannot remove last active superuser'; end if;
 end if;
 update public.profiles set role=p_role,active=p_active where id=p_user_id;
 insert into public.role_audit(actor_id,action,subject,detail)
 values(actor,'employee.permissions_changed',p_user_id::text,
 jsonb_build_object('previous_role',old_role,'new_role',p_role,'active',p_active));
end $function$;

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
 if p_action in ('update','deadline','change_status','edit_dates','update_testing_notes') and
    (p_payload->>'expected_version')::integer is distinct from t.version
 then raise exception 'Version conflict: reload task before editing' using errcode='40001'; end if;
 -- A role with status override may reopen completed or cancelled tasks.
 if t.status in ('completed','cancelled') and p_action not in ('change_status','edit_dates')
 then raise exception 'Task is closed'; end if;
 stage:=t.status;
 -- Require an explicit stylist checkbox for this AI review cycle, or a reason
 -- for management to proceed without it. The reason is stored in the audit log.
 if (
  (t.status='review' and p_action in ('approve_ai','change_status'))
  or (p_action='change_status' and (p_payload->>'status') in ('ready','rework'))
 ) and t.stylist_reviewed_cycle is distinct from t.current_cycle then
  reason:=nullif(btrim(p_payload->>'bypass_reason'),'');
  if reason is null then
   raise exception 'Укажите причину отсутствия проверки стилистом' using errcode='22023';
  end if;
  if length(reason)>2000 then
   raise exception 'Причина отсутствия проверки стилистом слишком длинная' using errcode='22023';
  end if;
  insert into public.task_events(task_id,actor_id,action,details)
   values(t.id,uid,'stylist_bypass',jsonb_build_object(
    'reason',reason,'cycle',t.current_cycle,'decision',p_action,
    'requested_status',p_payload->>'status'
   ));
 end if;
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
  -- A manual override into either rework stage must never bypass the written
  -- reason. Ordinary reject_ai / reject_design already enforce it separately.
  -- Do not bypass the photo review flow with a generic status override.
  -- reject_ai and reject_design each verify the right review stage, selected
  -- photo slots, reviewer permissions and a nonempty reason.
  if target_status in ('rework','design_rework') then
   raise exception 'Для доработки откройте этап проверки, выберите фотографии и укажите причину' using errcode='22023';
  end if;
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
  if not private.has_permission(uid,'tasks.claim') or t.status<>'to_do'
     or (t.creator_id is not null and t.creator_id<>uid
         and not private.has_permission(uid,'workflow.override')) then
   raise exception 'Нельзя взять эту заявку' using errcode='42501';
  end if;
  if coalesce((p_payload->>'advance')::boolean,false) then
   -- "Начать работу" in guidance or an explicit Details status change.
   -- Preserve any already assigned creator.
   update public.tasks
      set creator_id=coalesce(t.creator_id,uid),status='in_progress'
    where id=t.id;
  elsif t.creator_id is null then
   -- Self-assignment in Details never moves the task.
   update public.tasks set creator_id=uid where id=t.id;
  else
   raise exception 'Креатор уже назначен. Начните работу кнопкой этапа'
    using errcode='22023';
  end if;
 when 'set_stylist' then
  if p_payload ? 'stylist_id' then
   raise exception 'Назначать конкретного стилиста можно только через право назначения сотрудников' using errcode='42501';
  end if;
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
   -- A handoff only advances the stage. A previously assigned stylist stays
   -- assigned, but the creator never chooses who receives the request.
   update public.tasks set
    creator_id=case when t.status='to_do' and t.creator_id is null then uid else t.creator_id end,
    stylist_required=true,status='stylist'
   where id=t.id;
  else update public.tasks set stylist_required=false,status='in_progress' where id=t.id; end if;
 when 'claim_stylist' then
  if not private.has_permission(uid,'styling.claim') or not private.has_permission(uid,'styling.finish')
    or t.status<>'stylist' or t.stylist_id is not null then
   raise exception 'Стилизация уже занята или недоступна' using errcode='42501';
  end if;
  update public.tasks set stylist_id=uid,stylist_required=true where id=t.id;
 when 'finish_stylist' then
  if not private.has_permission(uid,'styling.finish') or t.status<>'stylist'
    or (t.stylist_id is distinct from uid and not private.has_permission(uid,'workflow.override')) then
   raise exception 'Сначала возьмите заявку в работу' using errcode='42501';
  end if;
  update public.tasks set status='in_progress' where id=t.id;
 when 'submit_ai' then
  if (not private.has_permission(uid,'ai.submit') or not (uid=t.creator_id or private.has_permission(uid,'workflow.override'))) or t.status not in ('in_progress','rework') then raise exception 'Cannot submit AI'; end if;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 or missing_count>0 then raise exception 'Missing AI images or replacements'; end if;
  update public.tasks set status='review',current_cycle=t.current_cycle+1,stylist_reviewed_cycle=null where id=t.id;
 when 'stylist_review' then
  if not private.has_permission(uid,'styling.review') or t.status<>'review' then
   raise exception 'Стилист не может подтвердить эту проверку' using errcode='42501';
  end if;
  -- Managers cannot mark themselves as a stylist: only the assigned stylist
  -- (or an actual stylist where nobody is assigned) can use this checkbox.
  if t.stylist_id is not null and uid<>t.stylist_id
   and not private.has_permission(uid,'workflow.override') then
   raise exception 'Подтвердить проверку может только стилист' using errcode='42501';
  end if;
  if p_payload->'checked' is distinct from 'true'::jsonb then
   raise exception 'Проверка стилиста подтверждается только кнопкой «Утвердить»' using errcode='22023';
  end if;
  if not exists(select 1 from public.asset_slots where task_id=t.id
     and kind='ai' and removed_at is null and current_version_id is not null) then
   raise exception 'Для проверки нужны AI-изображения' using errcode='22023';
  end if;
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
  if not private.has_permission(uid,'ai.approve') or t.status<>'review' then
   raise exception 'Not allowed to approve AI';
  end if;
  -- The bypass was already checked and logged by the common guard above.
  reason:=case when t.stylist_reviewed_cycle=t.current_cycle
   then null else nullif(btrim(p_payload->>'bypass_reason'),'') end;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 or missing_count>0 then raise exception 'AI image set incomplete'; end if;
  select * into c from public.categories where id=t.category_id;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  update public.tasks set ai_approved_at=now(),status=case when c.route='design' then 'design' else 'ready' end,stylist_bypass_reason=reason where id=t.id;
 when 'start_test' then
  if (not private.has_permission(uid,'testing.start') or not (uid=coalesce(t.manager_id,t.created_by) or private.has_permission(uid,'workflow.override'))) or t.status<>'ready' then raise exception 'Cannot start test'; end if;
  update public.tasks set status='testing' where id=t.id;
 when 'update_testing_notes' then
  -- Text attached to the testing stage; follows the same assignment and
  -- permission rules as the testing screenshots and final report.
  if t.status<>'testing'
     or not (uid=coalesce(t.manager_id,t.created_by) or private.has_permission(uid,'workflow.override'))
     or not (private.has_permission(uid,'files.upload_test') or private.has_permission(uid,'testing.finish')) then
   raise exception 'Нет прав на изменение текста тестирования' using errcode='42501';
  end if;
  if jsonb_typeof(p_payload->'notes') is distinct from 'string' then
   raise exception 'Укажите текст тестирования' using errcode='22023';
  end if;
  if char_length(btrim(p_payload->>'notes'))>5000 then
   raise exception 'Текст тестирования не должен превышать 5000 символов' using errcode='22023';
  end if;
  update public.tasks set testing_notes=btrim(p_payload->>'notes') where id=t.id;
 when 'finish_test' then
  if (not private.has_permission(uid,'testing.finish') or not (uid=coalesce(t.manager_id,t.created_by) or private.has_permission(uid,'workflow.override'))) or t.status<>'testing' then raise exception 'Cannot finish test'; end if;
  -- Complete testing without CTR values.
  insert into public.test_results(task_id,used_main,notes)
  values(t.id,coalesce((p_payload->>'used_main')::boolean,false),coalesce(p_payload->>'notes',''));
  update public.tasks set status='completed',completed_at=now() where id=t.id;
 when 'assign' then
  if not (p_payload ? 'creator_id' or p_payload ? 'stylist_id' or p_payload ? 'designer_id') then
   raise exception 'Выберите исполнителя' using errcode='22023';
  end if;
  if p_payload ? 'creator_id' and not (private.has_permission(uid,'tasks.assign') or private.has_permission(uid,'tasks.assign_creator')) then
   raise exception 'Нет прав назначать креатора' using errcode='42501';
  end if;
  if p_payload ? 'stylist_id' and not (private.has_permission(uid,'tasks.assign') or private.has_permission(uid,'tasks.assign_stylist')) then
   raise exception 'Нет прав назначать стилиста' using errcode='42501';
  end if;
  if p_payload ? 'designer_id' and not (private.has_permission(uid,'tasks.assign') or private.has_permission(uid,'tasks.assign_designer')) then
   raise exception 'Нет прав назначать дизайнера' using errcode='42501';
  end if;
  if p_payload ? 'stylist_id' then
   target:=(p_payload->>'stylist_id')::uuid;
   if target is null or not private.has_permission(target,'styling.finish') then raise exception 'Invalid stylist' using errcode='22023'; end if;
   if t.status not in ('to_do','in_progress','stylist') then raise exception 'На этом этапе стилиста назначить нельзя' using errcode='22023'; end if;
   -- Manager assignment does not change the workflow stage.
   update public.tasks set stylist_id=target,stylist_required=true where id=t.id;
  end if;
  if p_payload ? 'creator_id' then
   target:=(p_payload->>'creator_id')::uuid;
   if not private.has_permission(target,'tasks.claim') then raise exception 'Invalid creator'; end if;
   -- Assignment must not change the workflow stage.
   update public.tasks set creator_id=target where id=t.id;
  end if;
  if p_payload ? 'designer_id' then
   target:=(p_payload->>'designer_id')::uuid;
   if not private.has_permission(target,'design.submit') then raise exception 'Invalid designer'; end if;
   update public.tasks set designer_id=target where id=t.id;
  end if;
 when 'claim_design' then
  if not private.has_permission(uid,'design.claim') or not private.has_permission(uid,'design.submit')
    or t.status not in ('design','design_rework') or t.designer_id is not null then
   raise exception 'Дизайн уже занят или недоступен' using errcode='42501';
  end if;
  update public.tasks set designer_id=uid where id=t.id;
 when 'submit_design' then
  if not private.has_permission(uid,'design.submit') or t.status not in ('design','design_rework') then raise exception 'Cannot submit design'; end if;
  if t.designer_id is distinct from uid and not private.has_permission(uid,'workflow.override') then
   raise exception 'Сначала возьмите заявку в работу' using errcode='42501';
  end if;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 then raise exception 'Для отправки дизайна загрузите хотя бы одну фотографию' using errcode='22023'; end if;
  if missing_count>0 then raise exception 'Замените отклонённые фотографии дизайна перед повторной проверкой' using errcode='22023'; end if;
  insert into public.design_submissions(task_id,cycle,notes)
   values(t.id,t.design_cycle+1,coalesce(p_payload->>'notes',''));
  update public.tasks set status='design_review',design_cycle=t.design_cycle+1,
   designer_id=coalesce(t.designer_id,case when private.has_permission(uid,'design.submit') then uid else null end) where id=t.id;
 when 'approve_design' then
  if not private.has_permission(uid,'design.approve') or t.status<>'design_review' then raise exception 'Cannot approve design'; end if;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 or missing_count>0 then raise exception 'Нельзя утвердить неполный комплект дизайна' using errcode='22023'; end if;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null;
  update public.tasks set status='completed',completed_at=now() where id=t.id;
 when 'reject_design' then
  if not private.has_permission(uid,'design.reject') or t.status<>'design_review' then raise exception 'Cannot reject design'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),''); if reason is null then raise exception 'Reason required'; end if;
  select array_agg(distinct z::uuid) into selected_ids from jsonb_array_elements_text(coalesce(p_payload->'slot_ids','[]'::jsonb)) z;
  if selected_ids is null or cardinality(selected_ids)=0 then
   raise exception 'Выберите фотографии дизайна для доработки' using errcode='22023';
  end if;
  if selected_ids is not null then
   if (select count(*) from public.asset_slots where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null and id=any(selected_ids))<>cardinality(selected_ids) then raise exception 'Некорректный выбор фотографий дизайна' using errcode='22023'; end if;
   for s in select * from public.asset_slots where id=any(selected_ids) and removed_at is null loop
    insert into public.review_rejections(task_id,slot_id,version_id,cycle,stage,creator_id,reason,comment,reviewer_id)
     values(t.id,s.id,s.current_version_id,t.design_cycle,'design',t.designer_id,reason,coalesce(p_payload->>'comment',''),uid);
   end loop;
   update public.asset_slots set review_state='rejected' where task_id=t.id and kind='design' and id=any(selected_ids) and removed_at is null;
   update public.asset_slots set review_state='approved' where task_id=t.id and kind='design' and removed_at is null and current_version_id is not null and id<>all(selected_ids);
  end if;
  update public.tasks set status='design_rework' where id=t.id;
 when 'update' then
  if not (private.has_permission(uid,'tasks.edit_all') or (private.has_permission(uid,'tasks.edit_own') and coalesce(t.manager_id,t.created_by)=uid)) then
   if not (p_payload ? 'ld_article' or p_payload ? 'product_url' or p_payload ? 'description' or p_payload ? 'priority')
      or p_payload ? 'requested_photos' or p_payload ? 'source_url' then
    raise exception 'Нет доступных полей для изменения' using errcode='42501';
   end if;
   if p_payload ? 'ld_article' and not private.has_permission(uid,'tasks.edit_article') then
    raise exception 'Нет прав на изменение артикула' using errcode='42501';
   end if;
   if p_payload ? 'product_url' and not private.has_permission(uid,'tasks.edit_product_url') then
    raise exception 'Нет прав на изменение ссылки на товар' using errcode='42501';
   end if;
   if p_payload ? 'description' and not private.has_permission(uid,'tasks.edit_description') then
    raise exception 'Нет прав на изменение описания' using errcode='42501';
   end if;
   if p_payload ? 'priority' and not private.has_permission(uid,'tasks.edit_priority') then
    raise exception 'Нет прав на изменение приоритета' using errcode='42501';
   end if;
  end if;
  update public.tasks set
   product_url=coalesce(p_payload->>'product_url',t.product_url),
   ld_article=coalesce(p_payload->>'ld_article',t.ld_article),
   description=coalesce(p_payload->>'description',t.description),
   requested_photos=coalesce((p_payload->>'requested_photos')::integer,t.requested_photos),
   source_url=coalesce(p_payload->>'source_url',t.source_url),
   priority=coalesce(p_payload->>'priority',t.priority) where id=t.id;
 when 'edit_dates' then
  if not private.has_permission(uid,'tasks.edit_dates') then
   if p_payload ? 'started_at' and not private.has_permission(uid,'tasks.edit_start_date') then
    raise exception 'Нет прав на изменение даты начала' using errcode='42501';
   end if;
   if p_payload ? 'completed_at' and not private.has_permission(uid,'tasks.edit_completion_date') then
    raise exception 'Нет прав на изменение даты завершения' using errcode='42501';
   end if;
  end if;
  if not (p_payload ? 'started_at' or p_payload ? 'completed_at') then
   raise exception 'Выберите дату для изменения' using errcode='22023';
  end if;
  if p_payload ? 'started_at' then
   update public.tasks set started_at=nullif(btrim(p_payload->>'started_at'),'')::timestamptz where id=t.id;
  end if;
  if p_payload ? 'completed_at' then
   update public.tasks set completed_at=nullif(btrim(p_payload->>'completed_at'),'')::timestamptz where id=t.id;
  end if;
 when 'deadline' then
  if not private.has_permission(uid,'tasks.deadline') then raise exception 'Not allowed to change deadline'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),'');
  if reason is null then raise exception 'Deadline change reason required'; end if;
  update public.tasks set deadline_at=(p_payload->>'deadline_at')::timestamptz where id=t.id;
 when 'cancel' then
  if not (private.has_permission(uid,'tasks.cancel_all') or (private.has_permission(uid,'tasks.cancel_own') and uid=coalesce(t.manager_id,t.created_by))) then raise exception 'Not allowed'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),'');if reason is null then raise exception 'Cancellation reason required';end if;
  update public.tasks set status='cancelled' where id=t.id;
 else raise exception 'Unsupported action %',p_action;
 end case;
 update public.tasks set version=version+1,updated_at=now() where id=t.id returning * into newly;
 insert into public.task_events(task_id,actor_id,action,details)
 values(t.id,uid,p_action,jsonb_build_object('before',to_jsonb(t),'after',to_jsonb(newly),'payload',coalesce(p_payload,'{}'::jsonb)));
 return jsonb_build_object('task',to_jsonb(newly));
end $function$;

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
 (s.kind='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=coalesce(t.manager_id,t.created_by) or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled') and not exists(select 1 from public.asset_versions av where av.slot_id=s.id))
 or (s.kind='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist' and not exists(select 1 from public.asset_versions av where av.slot_id=s.id))
 or (s.kind='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and ((not exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status in ('in_progress','rework')) or (exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status='rework' and s.review_state in ('pending','rejected'))))
 or (s.kind='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and ((not exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status in ('design','design_rework')) or (exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status='design_rework' and s.review_state in ('pending','rejected'))))
 or (s.kind='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=coalesce(t.manager_id,t.created_by) or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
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
 (k='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=coalesce(t.manager_id,t.created_by) or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled'))
 or (k='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist')
 or (k='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('in_progress','rework'))
 or (k='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status in ('design','design_rework'))
 or (k='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=coalesce(t.manager_id,t.created_by) or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
 ) then raise exception 'Not permitted for this file kind/stage'; end if;
 -- The task row is locked, so simultaneous requests cannot exceed this cap.
 -- Unregistered slots count as reservations until removed.
 if (select count(*) from public.asset_slots
   where task_id=p_task_id and kind=k and removed_at is null and purge_token is null)>=15 then
   raise exception 'Нельзя прикрепить более 15 фотографий в одну группу' using errcode='22023';
 end if;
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
 (k='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=coalesce(t.manager_id,t.created_by) or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled') and not exists(select 1 from public.asset_versions av where av.slot_id=s.id))
 or (k='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist' and not exists(select 1 from public.asset_versions av where av.slot_id=s.id))
 or (k='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and ((not exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status in ('in_progress','rework')) or (exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status='rework' and s.review_state in ('pending','rejected'))))
 or (k='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and ((not exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status in ('design','design_rework')) or (exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status='design_rework' and s.review_state in ('pending','rejected'))))
 or (k='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=coalesce(t.manager_id,t.created_by) or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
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

CREATE OR REPLACE FUNCTION public.asset_remove_prepare(p_task_id uuid, p_slot_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  (s.kind='manager_reference' and private.has_permission(uid,'files.upload_manager') and (uid=coalesce(t.manager_id,t.created_by) or privileged))
  or (s.kind='stylist_reference' and private.has_permission(uid,'files.upload_stylist') and (t.stylist_id=uid or privileged))
  or (s.kind='ai' and private.has_permission(uid,'files.upload_ai') and (uid=t.creator_id or privileged))
  or (s.kind='design' and private.has_permission(uid,'files.upload_design') and (t.designer_id=uid or privileged))
  or (s.kind='test_screenshot' and private.has_permission(uid,'files.upload_test') and (uid=coalesce(t.manager_id,t.created_by) or privileged))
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
end $function$;
