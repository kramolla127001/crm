-- Integrate global module permissions, without changing user grants or request ACLs.
-- All RPC definitions retained; explicit analytics access denied before queries run.
-- The existing request-level analytics filter still requires primary-board visibility.
DO $migration$
DECLARE f regprocedure; def text;
 old_guard text:=' IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION ''Session expired'' USING errcode=''28000'';END IF;'||chr(10)||
 ' IF NOT private.crm_module_is_enabled(''canonical_analytics'') THEN RAISE EXCEPTION ''Analytics module disabled'' USING errcode=''42501'';END IF;';
BEGIN
 FOREACH f IN ARRAY ARRAY[
  'public.local_crm_analytics_catalog(text)'::regprocedure,
  'public.local_crm_analytics_overview(text,date,date,uuid)'::regprocedure,
  'public.local_crm_analytics_flow(text,date,date,uuid)'::regprocedure
 ] LOOP
  SELECT pg_get_functiondef(f) INTO STRICT def;
  IF (length(def)-length(replace(def,old_guard,'')))/length(old_guard)<>1 THEN
   RAISE EXCEPTION 'Unexpected analytics guard in %',f;
  END IF;
  EXECUTE replace(def,old_guard,' PERFORM private.crm_report_actor(p_token);');
 END LOOP;
END;
$migration$;

-- Runtime availability describes the caller's effective access. The separate
-- owner-only module_admin_get continues to return the actual configuration flag.
CREATE OR REPLACE FUNCTION public.local_crm_module_availability_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.local_actor(p_token);
BEGIN
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 RETURN jsonb_build_object('canonical_analytics',
  private.crm_module_is_enabled('canonical_analytics')
  AND private.crm_global_allowed(actor,'analytics.canonical_view'));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_availability_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_availability_get(text) TO service_role;

-- Serialize SQL catalog writes with permission changes, account/role/session
-- mutations and configuration edits; no change to the catalog business rules.
CREATE FUNCTION private.crm_global_mutation_actor(p_token text,p_keys text[])
RETURNS uuid LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE actor uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired or access disabled' USING errcode='28000'; END IF;
 IF p_keys IS NULL OR cardinality(p_keys)=0 OR EXISTS(
  SELECT 1 FROM unnest(p_keys) AS k(key) WHERE NOT coalesce(private.crm_global_allowed(actor,k.key),false)
 ) THEN RAISE EXCEPTION 'Global permission denied' USING errcode='42501'; END IF;
 RETURN actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_global_mutation_actor(text,text[]) FROM PUBLIC,anon,authenticated,service_role;

DO $migration$
DECLARE r record; def text; old_init text:='actor uuid := private.local_actor(p_token);';
BEGIN
 FOR r IN SELECT * FROM (VALUES
 ('public.local_create_product(text,text,text,text)'::regprocedure,'catalog.create'),
 ('public.local_update_product(text,uuid,timestamp with time zone,boolean,text,text,text)'::regprocedure,'catalog.edit'),
 ('public.local_delete_product(text,uuid,timestamp with time zone)'::regprocedure,'catalog.delete')
 ) AS x(fn,permission_key)
 LOOP
  SELECT pg_get_functiondef(r.fn) INTO STRICT def;
  IF (length(def)-length(replace(def,old_init,'')))/length(old_init)<>1 THEN
   RAISE EXCEPTION 'Unexpected catalog actor initialization in %',r.fn;
  END IF;
  EXECUTE replace(def,old_init,
   format('actor uuid := private.crm_global_mutation_actor(p_token,ARRAY[%L,%L]::text[]);','catalog.view',r.permission_key));
 END LOOP;
END;
$migration$;

-- Analytics publication and personal-report changes hold the configuration lock,
-- then the existing per-actor advisory lock, then verify the live session/account.
CREATE OR REPLACE FUNCTION private.crm_report_lock_actor(p_token text)
RETURNS uuid LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE actor uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_report_actor(p_token);
 PERFORM pg_advisory_xact_lock(hashtextextended('crm.analytics.report:'||actor::text,0));
 IF private.crm_global_mutation_actor(p_token,ARRAY['analytics.canonical_view']::text[]) IS DISTINCT FROM actor
 OR private.crm_report_actor(p_token) IS DISTINCT FROM actor THEN
  RAISE EXCEPTION 'Session changed' USING errcode='42501';
 END IF;
 RETURN actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_lock_actor(text) FROM PUBLIC,anon,authenticated,service_role;
