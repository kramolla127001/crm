-- Allow audited transitions between the two styling columns that share
-- tasks.status='stylist', without changing assignees or workflow permissions.
DO $migration$
DECLARE
 ddl text;
 old_guard constant text :=
  '  if target_status=t.status then raise exception ''Заявка уже находится в выбранном статусе''; end if;';
 new_guard constant text := $guard$
  if target_status=t.status then
   if target_status<>'stylist'
      or coalesce(p_payload->>'workflow_stage_id','') not in ('styling.queue','styling.active')
      or p_payload->>'workflow_stage_id' is not distinct from t.workflow_stage_id then
    raise exception 'Заявка уже находится в выбранном статусе' using errcode='22023';
   end if;
   if p_payload->>'workflow_stage_id'='styling.active' and t.stylist_id is null then
    raise exception 'Сначала назначьте стилиста' using errcode='22023';
   end if;
   update public.tasks set workflow_stage_id=p_payload->>'workflow_stage_id'
    where id=t.id;
  else
$guard$;
 old_tail constant text := E'   where id=t.id;\n when ''claim'' then';
 new_tail constant text := E'   where id=t.id;\n  end if;\n when ''claim'' then';
BEGIN
 SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure) INTO ddl;
 IF position('set workflow_stage_id=p_payload->>' in ddl)>0 THEN
  NULL; -- Already applied.
 ELSIF (length(ddl)-length(replace(ddl,old_guard,'')))/length(old_guard)=1
    AND (length(ddl)-length(replace(ddl,old_tail,'')))/length(old_tail)=1 THEN
  EXECUTE replace(replace(ddl,old_guard,new_guard),old_tail,new_tail);
 ELSE
  RAISE EXCEPTION 'Unexpected CRM task_transition function, refusing to patch';
 END IF;
END
$migration$;

-- Real-time refresh for stage-only updates. Status changes already refresh the
-- board through crm_task_status_realtime; avoid duplicate notifications.
DO $trigger$
BEGIN
 IF NOT EXISTS (
  SELECT 1 FROM pg_trigger WHERE tgrelid='public.tasks'::regclass
   AND tgname='crm_task_stage_realtime' AND NOT tgisinternal
 ) THEN
  CREATE TRIGGER crm_task_stage_realtime
  AFTER UPDATE OF workflow_stage_id ON public.tasks
  FOR EACH ROW
  WHEN ((OLD.workflow_stage_id IS DISTINCT FROM NEW.workflow_stage_id)
        AND (OLD.status IS NOT DISTINCT FROM NEW.status))
  EXECUTE FUNCTION public.crm_broadcast_task_list_change();
 END IF;
END
$trigger$;
