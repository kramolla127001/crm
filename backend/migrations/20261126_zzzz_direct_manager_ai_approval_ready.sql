-- Manager AI approval is a single audited command: it does not open a
-- second confirmation dialog, does not require a stylist-bypass note, and
-- always transitions the task from Review to Ready (including design routes).
-- Keep permissions, active-photo completeness checks and existing rejection
-- reasoning unchanged. Manual status overrides retain their bypass guard.
do $one_click_manager_ai_approval$
declare
 definition text;
 old_guard constant text := $old_guard$(t.status='review' and p_action in ('approve_ai','change_status'))$old_guard$;
 new_guard constant text := $new_guard$(t.status='review' and p_action='change_status')$new_guard$;
 old_approval constant text := $old_approval$  -- The bypass was already checked and logged by the common guard above.
  reason:=case when t.stylist_reviewed_cycle=t.current_cycle
   then null else nullif(btrim(p_payload->>'bypass_reason'),'') end;$old_approval$;
 new_approval constant text := $new_approval$  -- Manager approval is final. Stylist confirmation, when present, remains
  -- independently recorded in stylist_reviewed_cycle.
  reason:=null;$new_approval$;
 old_status constant text := $old_status$  select * into c from public.categories where id=t.category_id;
  update public.asset_slots set review_state='approved' where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  update public.tasks set ai_approved_at=now(),
    status=case when t.stylist_reviewed_cycle=t.current_cycle then 'ready'
                when c.route='design' then 'design' else 'ready' end,
    stylist_bypass_reason=reason where id=t.id;$old_status$;
 new_status constant text := $new_status$  update public.asset_slots set review_state='approved' where task_id=t.id and kind='ai' and removed_at is null and current_version_id is not null;
  update public.tasks set ai_approved_at=now(),
    status='ready',stylist_bypass_reason=null where id=t.id;$new_status$;
begin
 select pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
 into definition;
 if position(new_guard in definition)>0 and position(new_approval in definition)>0
    and position(new_status in definition)>0 then
   return;
 end if;
 if position(old_guard in definition)=0 or position(old_approval in definition)=0
    or position(old_status in definition)=0 then
   raise exception 'task_transition changed: inspect review-to-ready approval before applying';
 end if;
 if (length(definition)-length(replace(definition,old_guard,'')))<>length(old_guard)
    or (length(definition)-length(replace(definition,old_approval,'')))<>length(old_approval)
    or (length(definition)-length(replace(definition,old_status,'')))<>length(old_status) then
   raise exception 'task_transition review approval fragments are not unique';
 end if;
 execute replace(replace(replace(definition,old_guard,new_guard),
  old_approval,new_approval),old_status,new_status);
end $one_click_manager_ai_approval$;
