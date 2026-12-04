-- Production change already applied to Supabase oyrpoxnmprwomcbkjgfv.
-- The missing locked_until value is NULL when an account has no temporary ban.
-- SQL FALSE OR NULL is NULL, so the UI's strict is_locked === false check
-- previously rendered "Активен" unchecked for an active, unblocked admin.
-- The same NULL semantics impacted account unlock/activate guards.
-- This migration fixes only the status and guard calculations.
DO $fix_lock_null$
DECLARE
 source text;
 before_status constant text := '''is_locked'',u.locked_permanently OR u.locked_until>now()';
 after_status constant text := '''is_locked'',coalesce(u.locked_permanently,false) OR coalesce(u.locked_until>now(),false)';
 before_guard constant text := 'had_lock := target.locked_permanently OR target.locked_until>now();';
 after_guard constant text := 'had_lock := coalesce(target.locked_permanently,false) OR coalesce(target.locked_until>now(),false);';
BEGIN
 SELECT pg_get_functiondef('public.local_account_security(text,text,uuid)'::regprocedure)
 INTO source;
 IF length(source)-length(replace(source,before_status,''))<>length(before_status)
    OR length(source)-length(replace(source,before_guard,''))<>length(before_guard) THEN
  RAISE EXCEPTION 'Unexpected local_account_security definition: no changes applied';
 END IF;
 EXECUTE replace(replace(source,before_status,after_status),before_guard,after_guard);
END
$fix_lock_null$;
