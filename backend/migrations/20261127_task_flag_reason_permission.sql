-- User-controlled task flag, visible on Kanban without changing workflow status.
-- Only users with the independent tasks.flag permission may add/change/remove it.
-- Each operation records a durable task event; old reasons remain in audit.
ALTER TABLE public.tasks
  ADD COLUMN IF NOT EXISTS is_flagged boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS flag_reason text,
  ADD COLUMN IF NOT EXISTS flagged_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS flagged_at timestamptz;

ALTER TABLE public.tasks DROP CONSTRAINT IF EXISTS tasks_flag_consistent;
ALTER TABLE public.tasks ADD CONSTRAINT tasks_flag_consistent CHECK (
  (is_flagged AND flag_reason IS NOT NULL
    AND char_length(btrim(flag_reason)) BETWEEN 1 AND 500
    AND flagged_at IS NOT NULL)
  OR (NOT is_flagged AND flag_reason IS NULL
    AND flagged_at IS NULL AND flagged_by IS NULL)
);

INSERT INTO public.app_permissions(key,label,group_name)
VALUES ('tasks.flag','Отмечать задачи и снимать отметки','Заявки')
ON CONFLICT(key) DO UPDATE
 SET label=excluded.label,group_name=excluded.group_name;

CREATE OR REPLACE FUNCTION private.set_task_flag(
 p_actor uuid, p_task_id uuid, p_flagged boolean, p_reason text, p_expected_version integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $task_flag_function$
DECLARE
 v_task public.tasks%rowtype;
 v_reason text := nullif(btrim(coalesce(p_reason,'')),'');
 v_previous_reason text;
BEGIN
 IF NOT private.has_permission(p_actor,'tasks.flag') THEN
   RAISE EXCEPTION 'Недостаточно прав для отметки заявки' USING errcode='42501';
 END IF;
 IF p_task_id IS NULL OR NOT private.can_view_task(p_task_id) THEN
   RAISE EXCEPTION 'Заявка недоступна' USING errcode='42501';
 END IF;
 IF p_flagged IS NULL THEN
   RAISE EXCEPTION 'Не указан тип операции' USING errcode='22023';
 END IF;
 IF p_flagged AND (v_reason IS NULL OR char_length(v_reason)>500) THEN
   RAISE EXCEPTION 'Причина отметки должна содержать от 1 до 500 символов' USING errcode='22023';
 END IF;
 SELECT * INTO v_task FROM public.tasks WHERE id=p_task_id FOR UPDATE;
 IF NOT FOUND THEN
   RAISE EXCEPTION 'Заявка не найдена' USING errcode='P0002';
 END IF;
 IF EXISTS (SELECT 1 FROM private.task_delete_requests WHERE task_id=p_task_id) THEN
   RAISE EXCEPTION 'Заявка удаляется, изменения недоступны' USING errcode='40001';
 END IF;
 IF p_expected_version IS NOT NULL AND v_task.version <> p_expected_version THEN
   RAISE EXCEPTION 'Заявка изменилась. Обновите список и повторите действие' USING errcode='40001';
 END IF;
 IF v_task.is_flagged=p_flagged AND
    (NOT p_flagged OR v_task.flag_reason=v_reason) THEN
   RETURN jsonb_build_object('task',to_jsonb(v_task));
 END IF;
 v_previous_reason := v_task.flag_reason;
 UPDATE public.tasks
 SET is_flagged=p_flagged,
     flag_reason=CASE WHEN p_flagged THEN v_reason ELSE NULL END,
     flagged_by=CASE WHEN p_flagged THEN p_actor ELSE NULL END,
     flagged_at=CASE WHEN p_flagged THEN now() ELSE NULL END,
     version=version+1, updated_at=now()
 WHERE id=p_task_id
 RETURNING * INTO v_task;
 INSERT INTO public.task_events(task_id,actor_id,action,details)
 VALUES(p_task_id,p_actor,
    CASE WHEN p_flagged THEN 'task_flagged' ELSE 'task_unflagged' END,
    jsonb_build_object('payload',jsonb_build_object(
      'reason',CASE WHEN p_flagged THEN v_reason ELSE v_previous_reason END)));
 RETURN jsonb_build_object('task',to_jsonb(v_task));
END
$task_flag_function$;

REVOKE ALL ON FUNCTION private.set_task_flag(uuid,uuid,boolean,text,integer)
 FROM PUBLIC, anon, authenticated;

-- Keep the authenticated CRM gateway as the only API entry point.
DO $flag_gateway$
DECLARE
 definition text;
 old_guard text := $old_guard$if p_op in ('task_command','asset_command','asset_remove_prepare','asset_remove_finalize') then$old_guard$;
 new_guard text := $new_guard$if p_op in ('task_command','task_flag_set','asset_command','asset_remove_prepare','asset_remove_finalize') then$new_guard$;
 old_route text := $old_route$elsif p_op='task_command' then$old_route$;
 new_route text := $new_route$elsif p_op='task_flag_set' then
  return private.set_task_flag(uid,
    nullif(p_data->>'task_id','')::uuid,
    nullif(p_data->>'flagged','')::boolean,
    p_data->>'reason',
    nullif(p_data->>'expected_version','')::integer);
 elsif p_op='task_command' then$new_route$;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
 INTO definition;
 IF position(new_guard in definition)>0 AND position(new_route in definition)>0 THEN
   RETURN;
 END IF;
 IF position(old_guard in definition)=0 OR position(old_route in definition)=0 THEN
   RAISE EXCEPTION 'Gateway changed; cannot install task flag safely';
 END IF;
 EXECUTE replace(replace(definition,old_guard,new_guard),old_route,new_route);
END $flag_gateway$;

-- Existing realtime subscribers already refresh on status/assignment updates.
-- Add the same invalidation for flag changes across browser sessions.
DROP TRIGGER IF EXISTS crm_task_flag_realtime ON public.tasks;
CREATE TRIGGER crm_task_flag_realtime
 AFTER UPDATE OF is_flagged,flag_reason ON public.tasks
 FOR EACH ROW
 WHEN (OLD.is_flagged IS DISTINCT FROM NEW.is_flagged
    OR OLD.flag_reason IS DISTINCT FROM NEW.flag_reason)
 EXECUTE FUNCTION public.crm_broadcast_task_list_change();
