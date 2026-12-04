-- Follow-up guard: OLD fields must only be examined on UPDATE, never INSERT.
CREATE OR REPLACE FUNCTION private.sync_task_workflow_stage()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
 -- On UPDATE, preserve an existing styling queue or active column if status
 -- itself did not change. Assigning a stylist does not advance the workflow.
 IF TG_OP='UPDATE' THEN
  IF OLD.status='stylist' AND NEW.status='stylist'
     AND OLD.workflow_stage_id IN ('styling.queue','styling.active') THEN
   IF NEW.workflow_stage_id NOT IN ('styling.queue','styling.active') THEN
    RAISE EXCEPTION 'Invalid styling workflow stage' USING ERRCODE='22023';
   END IF;
   RETURN NEW;
  END IF;
 END IF;
 -- INSERT and actual status changes still follow the canonical route.
 NEW.workflow_stage_id:=private.task_live_workflow_stage(
  NEW.status,NEW.creator_id,NEW.stylist_id,NEW.category_id);
 IF NEW.workflow_stage_id IS NULL THEN
  RAISE EXCEPTION 'No matching workflow stage for %',NEW.status USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END;
$function$;
