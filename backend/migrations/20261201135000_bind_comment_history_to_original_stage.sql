-- Preserve the original stage identity of historical discussions, even
-- when somebody comments on an earlier stage after the task has progressed.
-- Comments carry a stable stage_id (entered:<event_id>:<status>, <id>:to_do,
-- current:<status>); using only created_at would leak/omit those comments.
CREATE OR REPLACE FUNCTION private.history_stage_for_comment(
 p_task uuid,p_stage_id text,p_time timestamptz
) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT COALESCE(
   CASE
     WHEN p_stage_id ~ '^[0-9]{1,18}:to_do$' THEN 'intake.todo'
     WHEN p_stage_id ~ '^entered:[0-9]{1,18}:[a-z_]{2,32}$' THEN
       (SELECT NULLIF(e.details #>> '{after,workflow_stage_id}','')
        FROM public.task_events e
        WHERE e.task_id=p_task AND e.id=split_part(p_stage_id,':',2)::bigint
          AND e.details #>> '{after,status}'=split_part(p_stage_id,':',3)
        LIMIT 1)
     ELSE NULL
   END,
   private.history_stage_at(p_task,p_time)
 );
$f$;
REVOKE ALL ON FUNCTION private.history_stage_for_comment(uuid,text,timestamptz)
 FROM PUBLIC,anon,authenticated;

DO $patch$
DECLARE def text; fn text;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO def;
 IF strpos(def,'private.history_stage_at(sc.task_id,sc.created_at)')=0
 THEN RAISE EXCEPTION 'Missing archived-stage comment guard'; END IF;
 def:=replace(def,'private.history_stage_at(sc.task_id,sc.created_at)',
   'private.history_stage_for_comment(sc.task_id,sc.stage_id,sc.created_at)');
 EXECUTE def;

 SELECT pg_get_functiondef('public.local_list_stage_comments(text,uuid)'::regprocedure) INTO def;
 IF strpos(def,'private.history_stage_at(c.task_id,c.created_at)')=0
 THEN RAISE EXCEPTION 'Missing live-stage comment guard'; END IF;
 def:=replace(def,'private.history_stage_at(c.task_id,c.created_at)',
   'private.history_stage_for_comment(c.task_id,c.stage_id,c.created_at)');
 EXECUTE def;

 SELECT pg_get_functiondef('public.local_comment_photo_url_allowed(text,text)'::regprocedure) INTO def;
 IF strpos(def,'private.history_stage_at(comment.task_id,comment.created_at)')=0
 THEN RAISE EXCEPTION 'Missing comment photo guard'; END IF;
 def:=replace(def,'private.history_stage_at(comment.task_id,comment.created_at)',
   'private.history_stage_for_comment(comment.task_id,comment.stage_id,comment.created_at)');
 EXECUTE def;

 FOREACH fn IN ARRAY ARRAY[
  'public.local_add_stage_comment(text,uuid,text,text)',
  'public.local_add_stage_comment_with_photos(text,uuid,text,text,jsonb)',
  'public.local_stage_comment_photo_access(text,uuid,text)'
 ] LOOP
  SELECT pg_get_functiondef(fn::regprocedure) INTO def;
  IF strpos(def,'if not private.local_task_stage_exists(p_task_id,p_stage_id) then')=0 THEN
   RAISE EXCEPTION 'Unexpected function %: stage validation missing',fn;
  END IF;
  def:=replace(def,
   'if not private.local_task_stage_exists(p_task_id,p_stage_id) then',
   $check$if not private.history_stage_allowed(v_actor,
       private.history_stage_for_comment(p_task_id,p_stage_id,now())) then
     raise exception 'Нет доступа к истории этого этапа' using errcode='42501';
   end if;
   if not private.local_task_stage_exists(p_task_id,p_stage_id) then$check$);
  EXECUTE def;
 END LOOP;
END $patch$;
