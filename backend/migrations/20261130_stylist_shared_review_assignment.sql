-- Shared stylist AI review and explicit reviewer assignment.
-- Existing task permissions, workflow states and snapshot logic are preserved.
CREATE OR REPLACE FUNCTION private.can_view_task(p_task uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS(
   SELECT 1
   FROM public.tasks t
   JOIN public.profiles viewer ON viewer.id=auth.uid() AND viewer.active
   JOIN public.app_roles rights ON rights.slug=viewer.role AND rights.active
   LEFT JOIN public.categories category ON category.id=t.category_id
   WHERE t.id=p_task
   AND (
     private.has_permission(auth.uid(),'tasks.view_all')
     OR (
       private.has_permission(auth.uid(),'tasks.view_own')
       AND auth.uid() IN (
         t.created_by,COALESCE(t.manager_id,t.created_by),
         t.secondary_manager_id,t.creator_id,t.stylist_id,t.designer_id
       )
     )
     OR (
       private.has_permission(auth.uid(),'tasks.view_details')
       AND (
         (t.status='to_do' AND 'intake.todo'=ANY(rights.workflow_columns))
         OR (t.status='in_progress' AND t.creator_id IS NULL
             AND 'creator.active'=ANY(rights.workflow_columns))
         OR (t.status='stylist' AND t.stylist_id IS NULL
             AND 'styling.queue'=ANY(rights.workflow_columns))
         OR (t.status='ready' AND category.route='design'
             AND 'design.queue'=ANY(rights.workflow_columns))
         OR (t.status='ready' AND category.route<>'design'
             AND 'testing.queue'=ANY(rights.workflow_columns))
         -- Shared AI review/rework for the configured stylist role only.
         OR (viewer.role='stylist' AND t.status IN ('review','rework')
             AND 'creator.review'=ANY(rights.workflow_columns))
       )
     )
   )
 )
$function$;

CREATE OR REPLACE FUNCTION public.task_transition(p_type text, p_task_id uuid, p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 uid uuid:=auth.uid(); role_name text; t public.tasks%rowtype; c public.categories%rowtype;
 catalog_item public.catalog_products%rowtype;
 newly public.tasks%rowtype; selected_ids uuid[]; selected_count integer; image_count integer;
 missing_count integer; pending_stylist boolean; target uuid; target_status text; reason text; stage text; s public.asset_slots%rowtype;
begin
 if uid is null then raise exception 'Authentication required'; end if;
 role_name:=private.user_role(uid);
 if role_name='pending' then raise exception 'Role not assigned'; end if;
 if p_type='create' then
  if not private.has_permission(uid,'tasks.create') then raise exception 'Not allowed to create'; end if;
  if nullif(btrim(p_payload->>'ld_article'),'') is null then
   raise exception 'Укажите артикул товара из каталога' using errcode='22023';
  end if;
  if char_length(btrim(p_payload->>'ld_article'))>100 OR
     btrim(p_payload->>'ld_article') ~ '[[:cntrl:]]' THEN
   raise exception 'Недопустимый артикул товара' using errcode='22023';
  end if;
  -- The catalog is authoritative. Ignore client category and URL.
  SELECT * INTO catalog_item FROM public.catalog_products
   WHERE lower(article)=lower(btrim(p_payload->>'ld_article')) AND active FOR SHARE;
  IF NOT FOUND THEN
   RAISE EXCEPTION 'Артикул отсутствует в каталоге товаров' USING ERRCODE='22023';
  END IF;
  -- The catalog category is free text; the CRM funnel is separately chosen.
  IF NULLIF(p_payload->>'category_id','') IS NULL THEN
   RAISE EXCEPTION 'Выберите воронку заявки' USING ERRCODE='22023';
  END IF;
  SELECT * INTO c FROM public.categories
   WHERE id=(p_payload->>'category_id')::uuid
     AND active AND deleted_at IS NULL FOR SHARE;
  IF NOT FOUND THEN
   RAISE EXCEPTION 'Воронка заявки недоступна' USING ERRCODE='22023';
  END IF;
  if p_task_id is not null AND NOT EXISTS(
   SELECT 1 FROM private.task_creation_drafts
   WHERE id=p_task_id AND owner_id=uid AND state='open' AND expires_at>now()
  ) THEN
   RAISE EXCEPTION 'Не разрешён идентификатор новой заявки' USING errcode='42501';
  END IF;
  insert into public.tasks(id,category_id,product_url,ld_article,description,requested_photos,source_url,priority,created_by,deadline_at,catalog_product_id)
  values(coalesce(p_task_id,gen_random_uuid()),c.id,catalog_item.product_url,catalog_item.article,coalesce(p_payload->>'description',''),
   coalesce((p_payload->>'requested_photos')::integer,9),coalesce(p_payload->>'source_url',''),
   coalesce(p_payload->>'priority','Medium'),uid,now()+make_interval(days=>c.deadline_days),catalog_item.id)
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
  (t.status='review' and p_action='change_status' and p_payload->>'status'<>'cancelled')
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

  if target_status='cancelled' and nullif(btrim(p_payload->>'reason'),'') is null then
    raise exception 'Укажите причину отмены заявки' using errcode='22023';
  end if;
  if target_status=t.status then
   if target_status<>'stylist'
      or coalesce(p_payload->>'workflow_stage_id','') not in ('styling.queue','styling.active')
      or p_payload->>'workflow_stage_id' is not distinct from t.workflow_stage_id then
    raise exception 'Заявка уже находится в выбранном статусе' using errcode='22023';
   end if;
   if p_payload->>'workflow_stage_id'='styling.active' and t.stylist_id is null then
    raise exception 'Сначала назначьте стилиста' using errcode='22023';
   end if;
   update public.tasks set workflow_stage_id=p_payload->>'workflow_stage_id'
    where id=t.id;
  else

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
  end if;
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
  -- Guard an explicit reviewer takeover against stale modal data.
  if t.status='review' and t.stylist_id is not null
     and t.stylist_id is distinct from uid
     and (p_payload->>'expected_version')::integer is distinct from t.version then
   raise exception 'Version conflict: reload task before editing' using errcode='40001';
  end if;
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
    or (t.status='review' and t.stylist_id is distinct from uid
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
  -- Stylist review is confirmation-only; an accidental ai.reject grant does
  -- not allow the stylist account to reject creator photos.
  if t.status<>'review' or role_name='stylist'
     or not private.has_permission(uid,'ai.reject') then
   raise exception 'Нет прав на отправку AI-фотографий на доработку' using errcode='42501';
  end if;
  -- Reject legacy clients choosing the removed stylist rejection path.
  if p_payload ? 'reviewer_role'
     and p_payload->>'reviewer_role'<>'manager' then
   raise exception 'Отправка фотографий на доработку от имени стилиста недоступна' using errcode='42501';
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
   if target is null or not (
      (t.status in ('review','rework') and private.has_permission(target,'styling.review'))
      or (t.status not in ('review','rework') and private.has_permission(target,'styling.finish'))
    ) then raise exception 'Недоступный стилист для данного этапа' using errcode='22023'; end if;
   if t.status not in ('to_do','in_progress','stylist','review','rework') then
    raise exception 'На этом этапе стилиста назначить нельзя' using errcode='22023';
   end if;
   if t.status='review' and t.stylist_reviewed_cycle is not distinct from t.current_cycle then
    raise exception 'Текущий цикл уже проверен стилистом' using errcode='22023';
   end if;
   -- Assignment preserves the stage and status.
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
