-- E5.5b first independently enforceable module: canonical analytics.
-- Legacy navigation flags remain presentation-only. No permission grants.
CREATE TABLE private.crm_module_availability (
 module_key text PRIMARY KEY CHECK(module_key IN ('canonical_analytics')),
 enabled boolean NOT NULL DEFAULT true
);
ALTER TABLE private.crm_module_availability ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_module_availability FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO private.crm_module_availability(module_key,enabled) VALUES('canonical_analytics',true);
CREATE FUNCTION private.crm_module_is_enabled(p_key text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT coalesce((SELECT enabled FROM private.crm_module_availability WHERE module_key=p_key),false) $f$;
REVOKE ALL ON FUNCTION private.crm_module_is_enabled(text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.local_crm_module_availability_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 RETURN jsonb_build_object('canonical_analytics',private.crm_module_is_enabled('canonical_analytics'));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_availability_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_availability_get(text) TO service_role;
CREATE FUNCTION public.local_crm_module_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE rev bigint;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,rev);
 RETURN jsonb_build_object('configuration_revision',rev::text,'canonical_analytics',private.crm_module_is_enabled('canonical_analytics'));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_admin_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_admin_get(text) TO service_role;
CREATE FUNCTION public.local_crm_module_admin_set(p_token text,p_expected_revision bigint,p_key text,p_enabled boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid;old boolean;rev bigint;
BEGIN
 actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_key IS DISTINCT FROM 'canonical_analytics' OR p_enabled IS NULL THEN RAISE EXCEPTION 'Unsupported module' USING errcode='22023';END IF;
 SELECT enabled INTO STRICT old FROM private.crm_module_availability WHERE module_key=p_key FOR UPDATE;
 rev:=p_expected_revision;
 IF old IS DISTINCT FROM p_enabled THEN
  UPDATE private.crm_module_availability SET enabled=p_enabled WHERE module_key=p_key;
  rev:=private.e1_admin_record(actor,'system.module.set',p_key,jsonb_build_object('enabled',old),jsonb_build_object('enabled',p_enabled));
 END IF;
 RETURN jsonb_build_object('configuration_revision',rev::text,'canonical_analytics',p_enabled);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_admin_set(text,bigint,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_admin_set(text,bigint,text,boolean) TO service_role;
