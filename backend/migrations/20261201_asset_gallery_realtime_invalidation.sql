-- The existing signal-only public channel already refetches ["task"] React Query
-- queries, including the open modal's ["task", id, "slots"] gallery cache.
-- Photo mutations do not necessarily change tasks.status/workflow_stage_id,
-- so the task-table Realtime triggers cannot notify other logged-in users.
--
-- Reuse the existing zero-data broadcaster: no task IDs, file paths, names,
-- CRM sessions or authorization information leave the database.
-- Trigger on slot creation, deletion, replacement, review decisions and
-- archival/removal; uploads are visible after current_version_id is set.
DROP TRIGGER IF EXISTS crm_asset_gallery_realtime ON public.asset_slots;
CREATE TRIGGER crm_asset_gallery_realtime
  AFTER INSERT OR DELETE OR UPDATE OF current_version_id, removed_at, review_state, task_id
  ON public.asset_slots
  FOR EACH ROW
  EXECUTE FUNCTION public.crm_broadcast_task_list_change();
