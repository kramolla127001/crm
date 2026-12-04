-- A summary drop into Styling starts the assigned specialist's active stage.
-- A creator may hand off only in the same initial window as set_stylist.
-- Styling is never "in progress" without a named, eligible stylist.
DO $install_styling_summary_handoff$
DECLARE src text; old_gate text; new_gate text; new_branch text;
BEGIN
 SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure) INTO src;

 old_gate:='if p_action in (''update'',''deadline'',''change_status'',''edit_dates'',''update_testing_notes'')';
 new_gate:='if p_action in (''update'',''deadline'',''change_status'',''edit_dates'',''update_testing_notes'',''route_styling'')';
 IF strpos(src,new_gate)=0 THEN
  IF strpos(src,old_gate)=0 THEN RAISE EXCEPTION 'Cannot identify task action optimistic-version guard'; END IF;
  src:=replace(src,old_gate,new_gate);
 END IF;

 new_branch:=$branch$
 when 'route_styling' then
  -- Only users who can legitimately send work to Styling may transfer.
  -- Managers with assignment rights may also activate an existing styling queue.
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
  ) then raise exception 'Нет прав передать заявку стилисту в работу' using errcode='42501'; end if;
  target:=nullif(btrim(p_payload->>'stylist_id'),'')::uuid;
  if target is null or not exists (
   select 1 from public.profiles person
   where person.id=target AND person.active
   AND private.has_permission(person.id,'styling.finish')
  ) then raise exception 'Выберите действующего стилиста' using errcode='22023'; end if;
  if t.status='stylist' AND t.stylist_id=target then
   raise exception 'Этот стилист уже выполняет заявку' using errcode='22023';
  end if;
  update public.tasks
  set status='stylist',stylist_required=true,stylist_id=target,
      creator_id=case WHEN t.status='to_do' AND t.creator_id IS NULL AND
        private.has_permission(uid,'tasks.claim') THEN uid ELSE t.creator_id END
  where id=t.id;
$branch$;
 IF strpos(src,'when ''route_styling'' then')=0 THEN
  IF strpos(src,' when ''set_stylist'' then')=0 THEN
    RAISE EXCEPTION 'Cannot identify task_transition styling branch';
  END IF;
  src:=replace(src,' when ''set_stylist'' then',new_branch||' when ''set_stylist'' then');
 END IF;
 EXECUTE src;
END $install_styling_summary_handoff$;