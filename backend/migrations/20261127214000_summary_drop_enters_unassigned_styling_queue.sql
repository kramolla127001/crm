-- Summary handoffs always enter the FIRST column in the department.
-- Styling means styling.queue (unassigned), never styling.active.
-- Keep the existing authorization and optimistic concurrency checks.
DO $switch_summary_styling_to_queue$
DECLARE
 src text;
 at_start integer;
 at_end integer;
 new_branch text;
BEGIN
 SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure) INTO src;
 IF src IS NULL THEN RAISE EXCEPTION 'task_transition is missing'; END IF;
 IF strpos(src,'-- Summary target starts in the unassigned styling queue.')>0 THEN RETURN; END IF;
 at_start:=strpos(src,' when ''route_styling'' then');
 at_end:=strpos(src,' when ''set_stylist'' then');
 IF at_start=0 OR at_end<=at_start THEN
  RAISE EXCEPTION 'Cannot find bounded route_styling action; refusing to modify transition logic';
 END IF;
 new_branch:=$branch$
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
      creator_id=case WHEN t.status='to_do' AND t.creator_id IS NULL AND
        private.has_permission(uid,'tasks.claim') THEN uid ELSE t.creator_id END
  where id=t.id;
$branch$;
 src:=left(src,at_start-1)||new_branch||substr(src,at_end);
 EXECUTE src;
END $switch_summary_styling_to_queue$;