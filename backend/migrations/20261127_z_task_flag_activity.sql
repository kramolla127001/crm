-- Show task flag reasons in the already-sanitized activity timeline.
-- Other sensitive event fields remain excluded; the full audit stays gated.
DO $flag_activity$
DECLARE
 v_fn text;
 v_old text := $old$'reason',case when e.action in ('reject_ai','reject_design')$old$;
 v_new text := $new$'reason',case when e.action in ('reject_ai','reject_design','task_flagged','task_unflagged')$new$;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
 INTO v_fn;
 IF position(v_new in v_fn)>0 THEN RETURN; END IF;
 IF position(v_old in v_fn)=0 THEN
  RAISE EXCEPTION 'Task activity sanitizer changed; inspect before adding flag reason';
 END IF;
 EXECUTE replace(v_fn,v_old,v_new);
END $flag_activity$;
