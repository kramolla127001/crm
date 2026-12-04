-- Canonical one-to-one stage IDs for every non-aggregate Kanban column.
-- Keep tasks.status for legacy business transitions, history and existing clients.
-- Completed departmental stages live on immutable task_phase_snapshots, not on
-- the current task row, so a single task can retain several Done snapshots.

CREATE OR REPLACE FUNCTION private.task_live_workflow_stage(
 p_status text,p_creator_id uuid,p_stylist_id uuid,p_category_id uuid
) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 SELECT CASE p_status
  WHEN 'to_do' THEN 'intake.todo'
  WHEN 'stylist' THEN CASE WHEN p_stylist_id IS NULL THEN 'styling.queue' ELSE 'styling.active' END
  WHEN 'in_progress' THEN 'creator.active'
  WHEN 'review' THEN 'creator.review'
  WHEN 'rework' THEN 'creator.review'
  WHEN 'ready' THEN CASE WHEN
    EXISTS(SELECT 1 FROM public.categories c WHERE c.id=p_category_id AND c.route='design')
    THEN 'design.queue' ELSE 'testing.queue' END
  WHEN 'design' THEN 'design.active'
  WHEN 'design_review' THEN 'design.review'
  WHEN 'design_rework' THEN 'design.review'
  WHEN 'testing' THEN 'testing.active'
  WHEN 'completed' THEN 'global.completed'
  WHEN 'cancelled' THEN 'global.cancelled'
  ELSE NULL
 END
$function$;
REVOKE ALL ON FUNCTION private.task_live_workflow_stage(text,uuid,uuid,uuid) FROM PUBLIC;

ALTER TABLE public.tasks
 ADD COLUMN IF NOT EXISTS workflow_stage_id text NOT NULL DEFAULT 'intake.todo';

CREATE OR REPLACE FUNCTION private.sync_task_workflow_stage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 NEW.workflow_stage_id:=private.task_live_workflow_stage(
  NEW.status,NEW.creator_id,NEW.stylist_id,NEW.category_id);
 IF NEW.workflow_stage_id IS NULL THEN
  RAISE EXCEPTION 'No matching workflow stage for %',NEW.status USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.sync_task_workflow_stage() FROM PUBLIC;
DROP TRIGGER IF EXISTS zz_sync_task_workflow_stage ON public.tasks;
CREATE TRIGGER zz_sync_task_workflow_stage
 BEFORE INSERT OR UPDATE ON public.tasks
 FOR EACH ROW EXECUTE FUNCTION private.sync_task_workflow_stage();

UPDATE public.tasks t SET workflow_stage_id=private.task_live_workflow_stage(
 t.status,t.creator_id,t.stylist_id,t.category_id)
WHERE t.workflow_stage_id IS DISTINCT FROM private.task_live_workflow_stage(
 t.status,t.creator_id,t.stylist_id,t.category_id);

ALTER TABLE public.tasks DROP CONSTRAINT IF EXISTS tasks_workflow_stage_id_check;
ALTER TABLE public.tasks ADD CONSTRAINT tasks_workflow_stage_id_check CHECK (
 workflow_stage_id=ANY(ARRAY[
 'intake.todo','styling.queue','styling.active','creator.active','creator.review',
 'design.queue','design.active','design.review','testing.queue','testing.active',
 'global.completed','global.cancelled'
 ]::text[])
);

-- Archive Done is a stage belonging to each frozen snapshot, not an active task.
ALTER TABLE public.task_phase_snapshots ADD COLUMN IF NOT EXISTS workflow_stage_id text;

UPDATE public.task_phase_snapshots s SET workflow_stage_id=
 CASE r.phase WHEN 'styling' THEN 'styling.done'
              WHEN 'creator' THEN 'creator.done'
              WHEN 'design' THEN 'design.done'
              WHEN 'testing' THEN 'testing.done' END
FROM public.task_phase_runs r
WHERE r.id=s.run_id AND s.workflow_stage_id IS DISTINCT FROM
 CASE r.phase WHEN 'styling' THEN 'styling.done'
              WHEN 'creator' THEN 'creator.done'
              WHEN 'design' THEN 'design.done'
              WHEN 'testing' THEN 'testing.done' END;

CREATE OR REPLACE FUNCTION private.sync_phase_snapshot_workflow_stage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE phase_name text;
BEGIN
 SELECT r.phase INTO phase_name FROM public.task_phase_runs r WHERE r.id=NEW.run_id;
 NEW.workflow_stage_id:= CASE phase_name
  WHEN 'styling' THEN 'styling.done'
  WHEN 'creator' THEN 'creator.done'
  WHEN 'design' THEN 'design.done'
  WHEN 'testing' THEN 'testing.done' ELSE NULL END;
 IF NEW.workflow_stage_id IS NULL THEN
  RAISE EXCEPTION 'No archive workflow stage for run %',NEW.run_id USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.sync_phase_snapshot_workflow_stage() FROM PUBLIC;
DROP TRIGGER IF EXISTS zz_sync_phase_snapshot_workflow_stage ON public.task_phase_snapshots;
CREATE TRIGGER zz_sync_phase_snapshot_workflow_stage
 BEFORE INSERT OR UPDATE ON public.task_phase_snapshots
 FOR EACH ROW EXECUTE FUNCTION private.sync_phase_snapshot_workflow_stage();
ALTER TABLE public.task_phase_snapshots
 ALTER COLUMN workflow_stage_id SET NOT NULL;
ALTER TABLE public.task_phase_snapshots DROP CONSTRAINT IF EXISTS phase_snapshots_workflow_stage_check;
ALTER TABLE public.task_phase_snapshots ADD CONSTRAINT phase_snapshots_workflow_stage_check
 CHECK (workflow_stage_id=ANY(ARRAY['styling.done','creator.done','design.done','testing.done']::text[]));

-- A change of category route only affects waiting department queues.
CREATE OR REPLACE FUNCTION private.resync_tasks_after_category_route_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF NEW.route IS DISTINCT FROM OLD.route THEN
  UPDATE public.tasks t SET workflow_stage_id=private.task_live_workflow_stage(
    t.status,t.creator_id,t.stylist_id,t.category_id)
  WHERE t.category_id=NEW.id AND t.status='ready';
 END IF;
 RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.resync_tasks_after_category_route_change() FROM PUBLIC;
DROP TRIGGER IF EXISTS zz_resync_task_stages_on_category_route ON public.categories;
CREATE TRIGGER zz_resync_task_stages_on_category_route
 AFTER UPDATE OF route ON public.categories
 FOR EACH ROW EXECUTE FUNCTION private.resync_tasks_after_category_route_change();

-- Creator reassigns a task to the START of Styling, never an earlier
-- stylist's active stage. This is an authorized set_stylist command only.
DO $handoff$
DECLARE src text; old_sql text; new_sql text;
BEGIN
 SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure) INTO src;
 old_sql:='creator_id=case when t.status=''to_do'' and t.creator_id is null then uid else t.creator_id end,'||chr(10)||
          '    stylist_required=true,status=''stylist''';
 new_sql:='creator_id=case when t.status=''to_do'' and t.creator_id is null then uid else t.creator_id end,'||chr(10)||
          '    stylist_id=null,stylist_required=true,status=''stylist''';
 IF strpos(src,new_sql)=0 THEN
  IF strpos(src,old_sql)=0 THEN
   RAISE EXCEPTION 'Cannot safely locate creator to stylist handoff SQL';
  END IF;
  EXECUTE replace(src,old_sql,new_sql);
 END IF;
END;
$handoff$;

-- When the stylist finishes without a pre-assigned creator, the request goes
-- into creator.active (its FIRST stage) for claiming, not into shared intake.
-- The server read rule must match the new, dedicated stage.
DO $access$
DECLARE src text; from_sql text; to_sql text;
BEGIN
 SELECT pg_get_functiondef('private.can_view_task(uuid)'::regprocedure) INTO src;
 from_sql:='(t.status=''in_progress'' AND t.creator_id IS NULL'||chr(10)||
   '             AND ''intake.todo''=ANY(rights.workflow_columns))';
 to_sql:='(t.status=''in_progress'' AND t.creator_id IS NULL'||chr(10)||
   '             AND ''creator.active''=ANY(rights.workflow_columns))';
 IF strpos(src,to_sql)=0 THEN
  IF strpos(src,from_sql)=0 THEN
   RAISE EXCEPTION 'Cannot safely locate unassigned creator stage read policy';
  END IF;
  EXECUTE replace(src,from_sql,to_sql);
 END IF;
END;
$access$;
