-- Stage-comment text and its signed media URLs must honor the same
-- server-side stage grants as archive history and regular event history.
-- The original comment records and photo objects remain untouched.
DO $guard$
DECLARE def text;
BEGIN
 SELECT pg_get_functiondef('public.local_list_stage_comments(text,uuid)'::regprocedure) INTO def;
 IF strpos(def,'from public.task_stage_comments c where c.task_id=p_task_id;')=0
 THEN RAISE EXCEPTION 'Unexpected stage comment list function'; END IF;
 def:=replace(def,
  'from public.task_stage_comments c where c.task_id=p_task_id;',
  'from public.task_stage_comments c where c.task_id=p_task_id'||E'\n'||
  '  and private.history_stage_allowed(v_actor,private.history_stage_at(c.task_id,c.created_at));');
 EXECUTE def;

 SELECT pg_get_functiondef('public.local_comment_photo_url_allowed(text,text)'::regprocedure) INTO def;
 IF strpos(def,'and private.has_permission(v_actor,''comments.view'')')=0
 THEN RAISE EXCEPTION 'Unexpected comment photo authorization'; END IF;
 def:=replace(def,
  'and private.has_permission(v_actor,''comments.view'')',
  'and private.has_permission(v_actor,''comments.view'')'||E'\n'||
  '    and private.history_stage_allowed(v_actor,private.history_stage_at(comment.task_id,comment.created_at))');
 EXECUTE def;
END $guard$;
