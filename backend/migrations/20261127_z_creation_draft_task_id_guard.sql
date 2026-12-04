-- Ordinary task_command clients may not supply a future task ID.
-- Only the permission-checked private draft commit reserves the final ID.
DO $guard_create_task_id$
DECLARE
 definition text;
 old_stmt text:=$old$elsif p_op='task_command' then
  requested_task_id:=nullif(p_data->>'task_id','')::uuid;$old$;
 new_stmt text:=$new$elsif p_op='task_command' then
  requested_task_id:=case when p_data->>'type'='create' then null
    else nullif(p_data->>'task_id','')::uuid end;$new$;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
 INTO definition;
 IF position(new_stmt in definition)>0 THEN RETURN; END IF;
 IF position(old_stmt in definition)=0 THEN
  RAISE EXCEPTION 'Unexpected gateway create branch; inspect before applying';
 END IF;
 EXECUTE replace(definition,old_stmt,new_stmt);
END $guard_create_task_id$;