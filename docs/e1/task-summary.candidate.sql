-- E1 read-only RPC candidate; not an applied migration.
-- Requires permission-core, extended scopes and protected administration.
-- The service-only RPC uses the established custom CRM session, not auth.uid().
-- SECURITY DEFINER is necessary here to read private grants and RLS-protected
-- tasks without granting service_role access to the private authorization tables.
BEGIN;
CREATE FUNCTION public.local_e1_task_summary(p_token text,p_task uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $e1$
DECLARE v_result jsonb;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN
  RAISE EXCEPTION 'Session expired' USING errcode='28000';
 END IF;
 -- Return the same error for an inaccessible or missing task. No row existence
 -- disclosure. Explicit projection: no descriptions, files, people or PII.
 SELECT jsonb_build_object('id',t.id,'number',t.number::text,'status',t.status)
 INTO v_result
 FROM public.tasks t
 WHERE t.id=p_task AND private.e1_has_task_permission(p_token,'tasks.view_details',t.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Task access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$e1$;
REVOKE ALL ON FUNCTION public.local_e1_task_summary(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_e1_task_summary(text,uuid) TO service_role;
COMMIT;
