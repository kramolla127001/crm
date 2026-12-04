-- Cancellation reasons were already audited, but the presentation-safe
-- task_activity API intentionally omitted most payload fields. Expose only
-- the reason of a real cancellation transition; never expose full snapshots.
DO $cancel_reason_activity$
DECLARE
 definition text;
 old_reason constant text := $old$'reason',case when e.action in ('reject_ai','reject_design','task_flagged','task_unflagged')
        then e.details #> '{payload,reason}' else null end$old$;
 new_reason constant text := $new$'reason',case when e.action in ('reject_ai','reject_design','task_flagged','task_unflagged')
         or (e.action in ('cancel','change_status','status_change') and
             e.details #>> '{after,status}'='cancelled')
        then e.details #> '{payload,reason}' else null end$new$;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO definition;
 IF position(new_reason in definition)>0 THEN RETURN; END IF;
 IF position(old_reason in definition)=0 THEN
  RAISE EXCEPTION 'Task activity sanitizer changed; inspect cancellation fields before applying';
 END IF;
 IF (length(definition)-length(replace(definition,old_reason,'')))<>length(old_reason) THEN
  RAISE EXCEPTION 'Task activity reason expression not unique';
 END IF;
 EXECUTE replace(definition,old_reason,new_reason);
END $cancel_reason_activity$;
