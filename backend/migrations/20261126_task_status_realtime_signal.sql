-- A signal-only Realtime broadcast: never expose task IDs, statuses, or user data.
-- Access to actual task data always remains behind the authenticated CRM gateway.
CREATE OR REPLACE FUNCTION public.crm_broadcast_task_list_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $body$
BEGIN
  BEGIN
    PERFORM realtime.send(
      '{}'::jsonb,
      'invalidate',
      'crm-task-list-invalidated-v1',
      false
    );
  EXCEPTION WHEN OTHERS THEN
    -- Realtime outages must not prevent legitimate task transitions.
    RAISE WARNING 'Could not publish CRM task list invalidation (SQLSTATE %)', SQLSTATE;
  END;
  RETURN COALESCE(NEW, OLD);
END;
$body$;

REVOKE ALL ON FUNCTION public.crm_broadcast_task_list_change()
  FROM PUBLIC, anon, authenticated;

-- Send only when the persisted status really changes, not on every update.
DROP TRIGGER IF EXISTS crm_task_status_realtime ON public.tasks;
CREATE TRIGGER crm_task_status_realtime
  AFTER UPDATE OF status ON public.tasks
  FOR EACH ROW
  WHEN (OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION public.crm_broadcast_task_list_change();

-- Keep list membership synchronized when tasks are created or deleted.
DROP TRIGGER IF EXISTS crm_task_insert_realtime ON public.tasks;
CREATE TRIGGER crm_task_insert_realtime
  AFTER INSERT ON public.tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.crm_broadcast_task_list_change();

DROP TRIGGER IF EXISTS crm_task_delete_realtime ON public.tasks;
CREATE TRIGGER crm_task_delete_realtime
  AFTER DELETE ON public.tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.crm_broadcast_task_list_change();
