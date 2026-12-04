-- Preserve previously assigned designers when AI approvals move their tasks
-- to Ready. Assigned designers may start the Design stage themselves;
-- other employees cannot take over occupied assignments.
do $ready_design_assignee$
declare
 definition text;
 old_guard text := $old$or t.designer_id is not null then$old$;
 new_guard text := $new$or (t.designer_id is not null and
      not (t.status='ready' and t.designer_id=uid)) then$new$;
 old_update text := $old_update$update public.tasks set designer_id=uid,$old_update$;
 new_update text := $new_update$update public.tasks set designer_id=coalesce(t.designer_id,uid),$new_update$;
begin
 select pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
   into definition;
 if position(new_guard in definition)>0 and position(new_update in definition)>0 then
   return;
 end if;
 if position(old_guard in definition)=0 or position(old_update in definition)=0 then
   raise exception 'task_transition.claim_design changed; check assigned designer workflow';
 end if;
 if (length(definition)-length(replace(definition,old_guard,'')))<>length(old_guard)
  or (length(definition)-length(replace(definition,old_update,'')))<>length(old_update) then
   raise exception 'task_transition.claim_design fragment not unique';
 end if;
 execute replace(replace(definition,old_guard,new_guard),old_update,new_update);
end $ready_design_assignee$;
