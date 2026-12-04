-- Stop accepting CTR in new test completion requests while preserving legacy data.
BEGIN;
ALTER TABLE public.test_results
  ALTER COLUMN ctr_best DROP NOT NULL,
  ALTER COLUMN ctr_worst DROP NOT NULL;

DO $migration$
DECLARE
 definition text;
 updated text;
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO definition
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='task_transition'
 AND pg_get_function_identity_arguments(p.oid)='p_type text, p_task_id uuid, p_action text, p_payload jsonb';
 IF definition IS NULL THEN RAISE EXCEPTION 'task_transition not found'; END IF;
 updated:=replace(definition,
$previous$
  if (p_payload->>'ctr_best')::numeric < (p_payload->>'ctr_worst')::numeric then raise exception 'CTR best must be >= worst'; end if;
  insert into public.test_results(task_id,ctr_best,ctr_worst,used_main,notes)
  values(t.id,(p_payload->>'ctr_best')::numeric,(p_payload->>'ctr_worst')::numeric,(p_payload->>'used_main')::boolean,coalesce(p_payload->>'notes',''));
$previous$,
$replacement$
  -- Complete testing without CTR values.
  insert into public.test_results(task_id,used_main,notes)
  values(t.id,coalesce((p_payload->>'used_main')::boolean,false),coalesce(p_payload->>'notes',''));
$replacement$);
 IF updated=definition THEN RAISE EXCEPTION 'finish_test branch no longer matches'; END IF;
 EXECUTE updated;

 SELECT pg_get_functiondef(p.oid) INTO definition
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='local_gateway'
 AND pg_get_function_identity_arguments(p.oid)='p_token text, p_op text, p_data jsonb';
 IF definition IS NULL THEN RAISE EXCEPTION 'local_gateway not found'; END IF;
 updated:=replace(definition,
$previous$
    'ctr_best',e.details #> '{payload,ctr_best}',
    'ctr_worst',e.details #> '{payload,ctr_worst}',
$previous$,
$replacement$
$replacement$);
 IF updated=definition THEN RAISE EXCEPTION 'task activity CTR fields missing'; END IF;

 definition:=updated;
 updated:=replace(definition,
$previous$
  return (select coalesce(jsonb_agg(to_jsonb(e) order by e.created_at desc),'[]'::jsonb) from public.task_events e where e.task_id=requested_task_id);
$previous$,
$replacement$
  return (select coalesce(jsonb_agg(
    (to_jsonb(e)-'details'||jsonb_build_object(
      'details',e.details #- '{payload,ctr_best}' #- '{payload,ctr_worst}'))
    order by e.created_at desc),'[]'::jsonb)
    from public.task_events e where e.task_id=requested_task_id);
$replacement$);
 IF updated=definition THEN RAISE EXCEPTION 'events response no longer matches'; END IF;

 definition:=updated;
 updated:=replace(definition,
$previous$
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb) from public.test_results r where r.task_id=requested_task_id);
$previous$,
$replacement$
  return (select coalesce(jsonb_agg(
    (to_jsonb(r)-'ctr_best'-'ctr_worst') order by r.created_at desc),
    '[]'::jsonb) from public.test_results r where r.task_id=requested_task_id);
$replacement$);
 IF updated=definition THEN RAISE EXCEPTION 'test results response no longer matches'; END IF;
 EXECUTE updated;
END;
$migration$;
COMMIT;