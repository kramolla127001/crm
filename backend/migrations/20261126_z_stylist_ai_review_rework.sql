-- Allow the assigned stylist to return selected creator images for revision
-- during the AI review stage, reusing the existing reject_ai pipeline.
-- Managers keep their independent ai.reject right. Stylists MUST be the
-- currently assigned reviewer and hold styling.review; unassigned stylists
-- must claim the task first. The existing branch still requires photo IDs,
-- a nonempty reason and records review_rejections and task_events.
--
-- This guarded patch preserves the currently deployed transition function,
-- including unrelated workflow and audit updates.
do $stylist_rework_migration$
declare
 definition text;
 old_guard constant text :=
  'if not private.has_permission(uid,''ai.reject'') or t.status<>''review'' then raise exception ''Not allowed to reject''; end if;';
 new_guard constant text :=
  'if t.status<>''review'' or not (
   private.has_permission(uid,''ai.reject'') or
   (t.stylist_id=uid and private.has_permission(uid,''styling.review''))
  ) then raise exception ''Not allowed to reject''; end if;';
begin
 select pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
 into definition;
 if position(new_guard in definition)>0 then
  return;
 end if;
 if position(old_guard in definition)=0 then
  raise exception 'task_transition.reject_ai guard changed; review before installing stylist rework';
 end if;
 if length(definition)-length(replace(definition,old_guard,''))<>length(old_guard) then
  raise exception 'task_transition.reject_ai guard not unique';
 end if;
 execute replace(definition,old_guard,new_guard);
end
$stylist_rework_migration$;
