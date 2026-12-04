-- Speed up role-scoped archive/event reconstruction without duplicating payloads.
CREATE INDEX IF NOT EXISTS task_events_stage_history_idx
 ON public.task_events(task_id,id DESC)
 WHERE NULLIF(details #>> '{after,workflow_stage_id}','') IS NOT NULL;

CREATE INDEX IF NOT EXISTS task_stage_comments_task_created_idx
 ON public.task_stage_comments(task_id,created_at,id);
