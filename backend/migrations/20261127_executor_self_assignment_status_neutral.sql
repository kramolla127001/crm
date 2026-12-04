-- Applied to CRM production Supabase: assignments do not move workflow status or personal column.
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
  if p_task_id is not null AND NOT EXISTS(
   SELECT 1 FROM private.task_creation_drafts
   WHERE id=p_task_id AND owner_id=uid AND state='open' AND expires_at>now()
  ) THEN
   RAISE EXCEPTION 'Не разрешён идентификатор новой заявки' USING errcode='42501';
  END IF;
  insert into public.tasks(id,category_id,product_url,ld_article,description,requested_photos,source_url,priority,created_by,deadline_at)
  values(coalesce(p_task_id,gen_random_uuid()),c.id,coalesce(p_payload->>'product_url',''),btrim(p_payload->>'ld_article'),coalesce(p_payload->>'description',''),
   coalesce((p_payload->>'requested_photos')::integer,9),coalesce(p_payload->>'source_url',''),
   coalesce(p_payload->>'priority','Medium'),uid,now()+make_interval(days=>c.deadline_days))
  returning * into newly;
  insert into public.task_events(task_id,actor_id,action,details) values(newly.id,uid,'created',jsonb_build_object('category',c.name,'deadline_days',c.deadline_days));
  return jsonb_build_object('task',to_jsonb(newly));
 end if;
 if p_type<>'action' then raise exception 'Invalid command type'; end if;
 select * into t from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then raise exception 'Not found or forbidden'; end if;
 if p_action in ('update','deadline','change_status','edit_dates','update_testing_notes','route_styling') and
    (p_payload->>'expected_version')::integer is distinct from t.version
 then raise exception 'Version conflict: reload task before editing' using errcode='40001'; end if;
 -- A role with status override may reopen completed or cancelled tasks.
 if t.status in ('completed','cancelled') and p_action not in ('change_status','edit_dates')
 then raise exception 'Task is closed'; end if;
 stage:=t.status;
 -- Require an explicit stylist checkbox for this AI review cycle, or a reason
 -- for management to proceed without it. The reason is stored in the audit log.
 if (
  (t.status='review' and p_action='change_status')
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
  if not private.has_permission(uid,'tasks.claim') or t.status not in ('to_do','in_progress')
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


 when 'route_styling' then
  -- Summary target starts in the unassigned styling queue.
  -- Keep exactly the same role and phase preconditions as before.
  if t.status not in ('to_do','in_progress','stylist')
  then raise exception 'Нельзя передать этот этап в стилизацию' using errcode='22023'; end if;
  if not (
   (t.status in ('to_do','in_progress') AND
    ((private.has_permission(uid,'styling.request') AND t.current_cycle=0 AND (
       (t.status='in_progress' AND
          (t.creator_id=uid OR private.has_permission(uid,'workflow.override')))
       OR (t.status='to_do' AND (
          t.creator_id=uid OR private.has_permission(uid,'workflow.override') OR
          (t.creator_id IS NULL AND private.has_permission(uid,'tasks.claim'))))
    )) OR private.has_permission(uid,'tasks.status_override')))
   OR (t.status='stylist' AND (
        private.has_permission(uid,'tasks.assign_stylist')
        OR private.has_permission(uid,'tasks.assign')
        OR private.has_permission(uid,'workflow.override')
    ))
  ) then raise exception 'Нет прав передать заявку в очередь стилистов' using errcode='42501'; end if;
  if p_payload ? 'stylist_id' then
   raise exception 'Сводная колонка не назначает конкретного стилиста' using errcode='22023';
  end if;
  if t.status='stylist' AND t.stylist_id IS NULL then
   raise exception 'Заявка уже в очереди стилистов' using errcode='22023';
  end if;
  update public.tasks
  set status='stylist',stylist_required=true,stylist_id=NULL,
      workflow_stage_id='styling.queue',creator_id=case WHEN t.status='to_do' AND t.creator_id IS NULL AND
        private.has_permission(uid,'tasks.claim') THEN uid ELSE t.creator_id END
  where id=t.id;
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
    stylist_id=null,stylist_required=true,status='stylist'
   where id=t.id;
  else update public.tasks set stylist_required=false,status='in_progress' where id=t.id; end if;
 when 'claim_stylist' then
  -- Assigning oneself keeps status and the personal queue unchanged.
  -- advance=true is used only for an explicit drag to styling.active.
  if not (
    (t.status='stylist' and (
      (t.stylist_id is null and private.has_permission(uid,'styling.claim')
       and private.has_permission(uid,'styling.finish'))
      or (t.stylist_id=uid and t.workflow_stage_id='styling.queue'
       and private.has_permission(uid,'styling.finish')
       and coalesce((p_payload->>'advance')::boolean,false))
    ))
    or (t.status='review' and t.stylist_id is null
     and private.has_permission(uid,'styling.claim_review')
     and private.has_permission(uid,'styling.review')
     and t.stylist_reviewed_cycle is distinct from t.current_cycle)
  ) then
   raise exception 'Проверка стилиста уже занята или недоступна' using errcode='42501';
  end if;
  if t.status='stylist' then
   update public.tasks set stylist_id=uid,stylist_required=true,
    workflow_stage_id=case when coalesce((p_payload->>'advance')::boolean,false)
     then 'styling.active' else t.workflow_stage_id end
   where id=t.id;
  else
   if coalesce((p_payload->>'advance')::boolean,false) then
    raise exception 'На проверке нельзя запускать этап стилизации' using errcode='22023';
   end if;
   update public.tasks set stylist_id=uid where id=t.id;
  end if;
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
  -- Only the assigned stylist can approve the entire AI photo set.
  -- Managers retain their independent final decision and bypass workflow.
  if t.stylist_id is distinct from uid then
   raise exception 'Сначала назначьте себя стилистом заявки' using errcode='42501';
  end if;
  if t.stylist_reviewed_cycle=t.current_cycle then
   raise exception 'Фотографии текущего цикла уже утверждены стилистом' using errcode='22023';
  end if;
  if p_payload->'checked' is distinct from 'true'::jsonb then
   raise exception 'Утвердите все фотографии одним действием' using errcode='22023';
  end if;
  if not exists(select 1 from public.asset_slots where task_id=t.id
     and kind='ai' and removed_at is null and current_version_id is not null) then
   raise exception 'Для проверки нужны AI-изображения' using errcode='22023';
  end if;
  if exists(select 1 from public.asset_slots where task_id=t.id
     and kind='ai' and removed_at is null
     and (current_version_id is null or review_state='rejected')) then
   raise exception 'Нельзя утвердить неполный набор AI-изображений' using errcode='22023';
  end if;
  update public.tasks set stylist_reviewed_cycle=t.current_cycle where id=t.id;
 when 'reject_ai' then
  if t.status<>'review' then
   raise exception 'Not allowed to reject' using errcode='42501';
  end if;
  -- Explicit reviewer context keeps superuser's two identical-looking
  -- decisions independent. The server validates the chosen capability;
  -- neither a manager nor a superuser can impersonate an assigned stylist.
  if p_payload ? 'reviewer_role' then
   if p_payload->>'reviewer_role'='stylist' then
    if t.stylist_id is distinct from uid
       or not private.has_permission(uid,'styling.review')
       or t.stylist_reviewed_cycle is not distinct from t.current_cycle then
     raise exception 'Нет прав на отправку от имени стилиста' using errcode='42501';
    end if;
   elsif p_payload->>'reviewer_role'='manager' then
    if not private.has_permission(uid,'ai.reject') then
     raise exception 'Нет прав на отправку от имени руководителя' using errcode='42501';
    end if;
   else
    raise exception 'Некорректная роль проверяющего' using errcode='22023';
   end if;
  elsif not (
   private.has_permission(uid,'ai.reject') or
   (t.stylist_id=uid and private.has_permission(uid,'styling.review')
    and t.stylist_reviewed_cycle is distinct from t.current_cycle)
  ) then
   raise exception 'Not allowed to reject' using errcode='42501';
  end if;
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
  -- Manager approval is final. Stylist confirmation, when present, remains
  -- independently recorded in stylist_reviewed_cycle.
  reason:=null;
  select count(*) into image_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  select count(*) into missing_count from public.asset_slots where task_id=t.id and kind='ai' and removed_at is null and (current_version_id is null or review_state='rejected');
  if image_count=0 or missing_count>0 then raise exception 'AI image set incomplete'; end if;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  update public.tasks set ai_approved_at=now(),
    status='ready',stylist_bypass_reason=null where id=t.id;
 when 'start_test' then
  if (not private.has_permission(uid,'testing.start') or not (uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id) or private.has_permission(uid,'workflow.override'))) or t.status<>'ready' then raise exception 'Cannot start test'; end if;
  update public.tasks set status='testing' where id=t.id;
 when 'update_testing_notes' then
  -- Text attached to the testing stage; follows the same assignment and
  -- permission rules as the testing screenshots and final report.
  if t.status<>'testing'
     or not (uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id) or private.has_permission(uid,'workflow.override'))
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
  if (not private.has_permission(uid,'testing.finish') or not (uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id) or private.has_permission(uid,'workflow.override'))) or t.status<>'testing' then raise exception 'Cannot finish test'; end if;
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
    or (t.status not in ('design','design_rework') and not
        (t.status='ready' and exists(
          select 1 from public.categories
          where id=t.category_id and route='design'
        ))) or (t.designer_id is not null and
      not (t.status='ready' and t.designer_id=uid)) then
   raise exception 'Дизайн уже занят или недоступен' using errcode='42501';
  end if;
  if coalesce((p_payload->>'advance')::boolean,false) then
   update public.tasks set designer_id=coalesce(t.designer_id,uid),
    status=case when t.status='ready' then 'design' else t.status end where id=t.id;
  elsif t.designer_id is null then
   update public.tasks set designer_id=uid where id=t.id;
  else
   raise exception 'Дизайнер уже назначен. Начните работу сменой статуса'
    using errcode='22023';
  end if;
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
  if not (private.has_permission(uid,'tasks.edit_all') or (private.has_permission(uid,'tasks.edit_own') and uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id))) then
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
  if not (private.has_permission(uid,'tasks.cancel_all') or (private.has_permission(uid,'tasks.cancel_own') and uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id))) then raise exception 'Not allowed'; end if;
  reason:=nullif(btrim(p_payload->>'reason'),'');if reason is null then raise exception 'Cancellation reason required';end if;
  update public.tasks set status='cancelled' where id=t.id;
 else raise exception 'Unsupported action %',p_action;
 end case;
 update public.tasks set version=version+1,updated_at=now() where id=t.id returning * into newly;
 insert into public.task_events(task_id,actor_id,action,details)
 values(t.id,uid,p_action,jsonb_build_object('before',to_jsonb(t),'after',to_jsonb(newly),'payload',coalesce(p_payload,'{}'::jsonb)));
 -- Archive completed department work after the transition event is committed
 -- in this same transaction, so the frozen history includes the handoff.
 perform private.record_workflow_phase(t.id,t.status,newly.status,p_action,uid);
 return jsonb_build_object('task',to_jsonb(newly));
end $function$;

CREATE OR REPLACE FUNCTION private.record_workflow_phase(p_task_id uuid, p_previous text, p_current text, p_action text, p_actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 t public.tasks%rowtype;
 next_phase text;
 next_state text;
 previous_phase text;
 archive_phase text;
 archive_assignee uuid;
 run_row public.task_phase_runs%rowtype;
 current_run uuid;
 new_iteration integer;
 file_data jsonb;
 history_data jsonb;
 event_cursor bigint;
begin
 select * into t from public.tasks where id=p_task_id;
 if not found then return; end if;
 -- Determine active work without reusing the same 'done' archive.
 next_phase:=case
  when p_current='stylist' then 'styling'
  when p_current in ('in_progress','review','rework') then 'creator'
  when p_current in ('design','design_review','design_rework') then 'design'
  when p_current='ready' then
   case when (select c.route from public.categories c where c.id=t.category_id)='design'
    then 'design' else 'testing' end
  when p_current='testing' then 'testing'
  else null end;
 previous_phase:=case
  when p_previous='stylist' then 'styling'
  when p_previous in ('in_progress','review','rework') then 'creator'
  when p_previous in ('design','design_review','design_rework') then 'design'
  when p_previous='ready' then
   case when (select c.route from public.categories c where c.id=t.category_id)='design'
    then 'design' else 'testing' end
  when p_previous='testing' then 'testing'
  else null end;
 -- Completion is explicit and never inferred from a task appearing somewhere
 -- in another employee's personalized board.
 archive_phase:=case
  when p_action='finish_stylist' or (p_previous='stylist' and p_current='in_progress') then 'styling'
  when p_action='approve_ai' or (p_previous='review' and p_current='ready') then 'creator'
  when p_action='approve_design' or (p_previous='design_review' and p_current='completed') then 'design'
  when p_action='finish_test' or (p_previous='testing' and p_current='completed') then 'testing'
  else null end;
 if archive_phase is not null then
  archive_assignee:=case archive_phase
   when 'styling' then t.stylist_id when 'creator' then t.creator_id
   when 'design' then t.designer_id else coalesce(t.manager_id,t.created_by) end;
  select * into run_row from public.task_phase_runs
   where task_id=t.id and phase=archive_phase and state not in ('done','cancelled')
   order by iteration desc limit 1 for update;
  if not found then
   select coalesce(max(iteration),0)+1 into new_iteration
    from public.task_phase_runs where task_id=t.id and phase=archive_phase;
   insert into public.task_phase_runs(task_id,phase,iteration,assignee_id,state,completed_at,completed_by)
    values(t.id,archive_phase,new_iteration,archive_assignee,'done',now(),p_actor)
    returning * into run_row;
  else
   update public.task_phase_runs set
    state='done',assignee_id=coalesce(assignee_id,archive_assignee),
    completed_at=now(),completed_by=p_actor,updated_at=now()
    where id=run_row.id returning * into run_row;
  end if;
  select max(e.id) into event_cursor from public.task_events e where e.task_id=t.id;
  select coalesce(jsonb_agg(jsonb_build_object(
   'slot_id',slot.id,'kind',slot.kind,'version_id',v.id,
   'path',v.storage_path,'filename',v.filename,
   'version_number',v.version_number,'created_at',v.created_at,
   'created_by',v.created_by) order by slot.kind,slot.slot_number),'[]'::jsonb)
   into file_data
   from public.asset_slots slot
   join public.asset_versions v on v.id=slot.current_version_id
   where slot.task_id=t.id and slot.removed_at is null;
  select jsonb_build_object(
   'events',coalesce((
    select jsonb_agg(jsonb_build_object(
     'id',e.id,'action',e.action,'actor_id',e.actor_id,
     'created_at',e.created_at,'details',e.details
    ) order by e.id) from public.task_events e where e.task_id=t.id
   ),'[]'::jsonb),
   'comments',coalesce((
    select jsonb_agg(to_jsonb(c) order by c.created_at,c.id)
    from public.task_comments c where c.task_id=t.id
   ),'[]'::jsonb),
   'stage_comments',coalesce((
    select jsonb_agg(to_jsonb(sc) || jsonb_build_object('photos',coalesce((
     select jsonb_agg(to_jsonb(p) order by p.created_at,p.id)
     from public.task_stage_comment_photos p where p.comment_id=sc.id
    ),'[]'::jsonb)) order by sc.created_at,sc.id)
    from public.task_stage_comments sc where sc.task_id=t.id
   ),'[]'::jsonb)
  ) into history_data;
  insert into public.task_phase_snapshots(
   run_id,task_id,event_cutoff_id,task_snapshot,file_versions,event_snapshot
  ) values(
   run_row.id,t.id,event_cursor,
   to_jsonb(t)||jsonb_build_object(
    'archived_phase',archive_phase,'archive_status',p_previous,
    'archive_iteration',run_row.iteration,'archived_by',p_actor),
   file_data,history_data
  ) on conflict(run_id) do nothing; -- Never rewrite an existing snapshot.
 end if;

 if p_current='cancelled' then
  update public.task_phase_runs set state='cancelled',updated_at=now()
   where task_id=t.id and state not in ('done','cancelled');
  return;
 end if;
 if next_phase is null then return; end if;
 next_state:=case
  when p_current='stylist' then case when t.workflow_stage_id='styling.active' then 'active' else 'queued' end
  when p_current='in_progress' then case when t.creator_id is null then 'queued' else 'active' end
  when p_current in ('review','design_review') then 'review'
  when p_current in ('rework','design_rework') then 'rework'
  when p_current in ('ready') then 'queued'
  else 'active' end;
 -- If the stage changes with a management override, close earlier unfinished
 -- run as cancelled instead of mistakenly preserving it as an active archive.
 if previous_phase is not null and previous_phase<>next_phase
    and previous_phase is distinct from archive_phase then
  update public.task_phase_runs set state='cancelled',updated_at=now()
   where task_id=t.id and phase=previous_phase
    and state not in ('done','cancelled');
 end if;
 select id into current_run from public.task_phase_runs
  where task_id=t.id and phase=next_phase and state not in ('done','cancelled')
  order by iteration desc limit 1 for update;
 if current_run is null then
  select coalesce(max(iteration),0)+1 into new_iteration
   from public.task_phase_runs where task_id=t.id and phase=next_phase;
  insert into public.task_phase_runs(task_id,phase,iteration,assignee_id,state)
   values(t.id,next_phase,new_iteration,
    case next_phase when 'styling' then t.stylist_id
     when 'creator' then t.creator_id when 'design' then t.designer_id
     else coalesce(t.manager_id,t.created_by) end,
    next_state);
 else
  update public.task_phase_runs set state=next_state,updated_at=now(),
    assignee_id=case next_phase when 'styling' then t.stylist_id
       when 'creator' then t.creator_id when 'design' then t.designer_id
       else coalesce(t.manager_id,t.created_by) end
   where id=current_run;
 end if;
end $function$;

CREATE OR REPLACE FUNCTION private.sync_task_workflow_stage()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 -- Assigning a stylist must not move their task out of the queue.
 IF TG_OP='UPDATE' AND OLD.status='stylist' AND NEW.status='stylist'
    AND OLD.workflow_stage_id IN ('styling.queue','styling.active') THEN
  IF NEW.workflow_stage_id NOT IN ('styling.queue','styling.active') THEN
   RAISE EXCEPTION 'Invalid styling workflow stage' USING ERRCODE='22023';
  END IF;
  RETURN NEW;
 END IF;
 NEW.workflow_stage_id:=private.task_live_workflow_stage(
  NEW.status,NEW.creator_id,NEW.stylist_id,NEW.category_id);
 IF NEW.workflow_stage_id IS NULL THEN
  RAISE EXCEPTION 'No matching workflow stage for %',NEW.status USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END;
$function$;
