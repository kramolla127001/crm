-- Canonical nine main statuses, derived from the unique live Kanban stage.
-- Internal task.status remains the transition substate (review/rework etc.).
-- No historical task conversion is necessary: all requests were cleared.
ALTER TABLE public.tasks
 ADD COLUMN main_status text GENERATED ALWAYS AS (
   CASE
    WHEN workflow_stage_id='intake.todo' THEN 'to_do'
    WHEN workflow_stage_id IN ('styling.queue','styling.active') THEN 'styling'
    WHEN workflow_stage_id='creator.active' THEN 'creator_work'
    WHEN workflow_stage_id='creator.review' THEN 'creator_review'
    WHEN workflow_stage_id IN ('design.queue','design.active') THEN 'design_work'
    WHEN workflow_stage_id='design.review' THEN 'design_review'
    WHEN workflow_stage_id IN ('testing.queue','testing.active') THEN 'testing_work'
    WHEN workflow_stage_id='global.completed' THEN 'completed'
    WHEN workflow_stage_id='global.cancelled' THEN 'cancelled'
    ELSE NULL
   END
 ) STORED;
ALTER TABLE public.tasks ADD CONSTRAINT tasks_main_status_valid
 CHECK (main_status IS NOT NULL);
COMMENT ON COLUMN public.tasks.main_status IS
 'Nine user-facing main statuses, automatically derived from the live workflow_stage_id; archived *.done phase snapshots are not live task statuses.';
