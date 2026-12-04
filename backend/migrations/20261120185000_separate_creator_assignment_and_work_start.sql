-- Assigning a creator no longer changes a task's status.
-- Start-work transitions require the explicit advance flag from the guide
-- or the manual status selector in task Details.
DO $migration$
DECLARE before_fn text; after_fn text;
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO before_fn
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='task_transition'
  AND pg_get_function_identity_arguments(p.oid)='p_type text, p_task_id uuid, p_action text, p_payload jsonb';
 IF before_fn IS NULL THEN RAISE EXCEPTION 'task_transition signature not found'; END IF;

 after_fn:=replace(before_fn,
$old$
 when 'claim' then
  if not private.has_permission(uid,'tasks.claim') or t.status<>'to_do' or t.creator_id is not null then raise exception 'Cannot claim'; end if;
  update public.tasks set creator_id=uid,status='in_progress' where id=t.id;
$old$,
$new$
 when 'claim' then
  if not private.has_permission(uid,'tasks.claim') or t.status<>'to_do'
     or (t.creator_id is not null and t.creator_id<>uid
         and not private.has_permission(uid,'workflow.override')) then
   raise exception 'Нельзя взять эту заявку' using errcode='42501';
  end if;
  if coalesce((p_payload->>'advance')::boolean,false) then
   -- "Начать работу" in guidance or an explicit Details status change.
   -- Preserve any already assigned creator.
   update public.tasks
      set creator_id=coalesce(t.creator_id,uid),status='in_progress'
    where id=t.id;
  elsif t.creator_id is null then
   -- Self-assignment in Details never moves the task.
   update public.tasks set creator_id=uid where id=t.id;
  else
   raise exception 'Креатор уже назначен. Начните работу кнопкой этапа'
    using errcode='22023';
  end if;
$new$);
 IF after_fn=before_fn THEN RAISE EXCEPTION 'claim branch did not match expected SQL'; END IF;

 before_fn:=after_fn;
 after_fn:=replace(before_fn,
$old$
   update public.tasks set creator_id=target,status=case when t.status='to_do' then 'in_progress' else t.status end where id=t.id;
$old$,
$new$
   -- Assignment must not change the workflow stage.
   update public.tasks set creator_id=target where id=t.id;
$new$);
 IF after_fn=before_fn THEN RAISE EXCEPTION 'assign branch did not match expected SQL'; END IF;

 EXECUTE after_fn;
END;
$migration$;