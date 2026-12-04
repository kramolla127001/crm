-- Notify visible task lists when membership changes after adding/removing a manager.
-- The existing broadcast emits no task data; each browser refetches through RBAC.
DROP TRIGGER IF EXISTS crm_task_managers_realtime ON public.tasks;
CREATE TRIGGER crm_task_managers_realtime
 AFTER UPDATE OF manager_id,secondary_manager_id ON public.tasks
 FOR EACH ROW
 WHEN (OLD.manager_id IS DISTINCT FROM NEW.manager_id
       OR OLD.secondary_manager_id IS DISTINCT FROM NEW.secondary_manager_id)
 EXECUTE FUNCTION public.crm_broadcast_task_list_change();
