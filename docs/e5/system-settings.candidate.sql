-- E5.5a: system-wide presentation settings, separate from permissions.
-- Do not seed roles, grants, sessions, or organization records.
CREATE TABLE private.crm_system_settings (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 app_name text NOT NULL DEFAULT 'CRM' CHECK(length(app_name) BETWEEN 1 AND 80 AND app_name=btrim(app_name) AND app_name !~ '[[:cntrl:]]'),
 timezone text NOT NULL DEFAULT 'UTC' CHECK(length(timezone) BETWEEN 1 AND 100),
 show_legacy_tasks boolean NOT NULL DEFAULT true,
 show_catalog boolean NOT NULL DEFAULT true,
 show_storage boolean NOT NULL DEFAULT true,
 show_analytics boolean NOT NULL DEFAULT true
);
ALTER TABLE private.crm_system_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_system_settings FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO private.crm_system_settings(singleton) VALUES(true);
CREATE FUNCTION private.crm_system_settings_snapshot()
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('app_name',s.app_name,'timezone',s.timezone,'navigation',jsonb_build_object(
 'legacy_tasks',s.show_legacy_tasks,'catalog',s.show_catalog,'storage',s.show_storage,'analytics',s.show_analytics))
 FROM private.crm_system_settings s WHERE singleton
$f$;
REVOKE ALL ON FUNCTION private.crm_system_settings_snapshot() FROM PUBLIC,anon,authenticated,service_role;
-- Authenticated presentation projection: no revision, grants, organization or other secrets.
CREATE FUNCTION public.local_crm_system_settings_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 RETURN private.crm_system_settings_snapshot();
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_get(text) TO service_role;
CREATE FUNCTION public.local_crm_system_settings_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN private.crm_system_settings_snapshot()||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_admin_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_admin_get(text) TO service_role;
-- Pure validation and normalization, reusable in isolated SQL checks.
CREATE FUNCTION private.crm_normalize_system_settings(p_settings jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE v_name text;v_zone text;v_nav jsonb;
BEGIN
 IF jsonb_typeof(p_settings) IS DISTINCT FROM 'object' OR pg_column_size(p_settings)>4096 THEN RAISE EXCEPTION 'Invalid settings' USING errcode='22023'; END IF;
 IF NOT (p_settings ?& ARRAY['app_name','timezone','navigation']) OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_settings) k WHERE k NOT IN ('app_name','timezone','navigation'))
 OR jsonb_typeof(p_settings->'app_name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_settings->'timezone') IS DISTINCT FROM 'string'
 THEN RAISE EXCEPTION 'Invalid settings fields' USING errcode='22023'; END IF;
 v_name:=btrim(p_settings->>'app_name'); v_zone:=p_settings->>'timezone'; v_nav:=p_settings->'navigation';
 IF length(v_name) NOT BETWEEN 1 AND 80 OR v_name ~ '[[:cntrl:]]' OR length(v_zone) NOT BETWEEN 1 AND 100
 OR NOT (v_zone='UTC' OR v_zone ~ '^[A-Za-z_+-]+(/[A-Za-z0-9_+-]+)+(p_token text,p_expected_revision bigint,p_settings jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_name text; v_zone text; v_nav jsonb; v_old jsonb; v_new jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 p_settings:=private.crm_normalize_system_settings(p_settings);
 v_name:=p_settings->>'app_name';v_zone:=p_settings->>'timezone';v_nav:=p_settings->'navigation';
 v_old:=private.crm_system_settings_snapshot();
 UPDATE private.crm_system_settings SET app_name=v_name,timezone=v_zone,show_legacy_tasks=(v_nav->>'legacy_tasks')::boolean,show_catalog=(v_nav->>'catalog')::boolean,show_storage=(v_nav->>'storage')::boolean,show_analytics=(v_nav->>'analytics')::boolean WHERE singleton;
 v_new:=private.crm_system_settings_snapshot();
 v_revision:=p_expected_revision;
 IF v_new IS DISTINCT FROM v_old THEN v_revision:=private.e1_admin_record(v_actor,'system.settings.save','system',v_old,v_new);END IF;
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_save(text,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_save(text,bigint,jsonb) TO service_role;
)
 OR v_zone LIKE 'posix/%' OR v_zone LIKE 'right/%'
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=v_zone)
 THEN RAISE EXCEPTION 'Invalid name or timezone' USING errcode='22023';END IF;
 IF jsonb_typeof(v_nav) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid navigation' USING errcode='22023';END IF;
 IF NOT(v_nav ?& ARRAY['legacy_tasks','catalog','storage','analytics']) OR EXISTS(SELECT 1 FROM jsonb_each(v_nav) e WHERE e.key NOT IN ('legacy_tasks','catalog','storage','analytics') OR jsonb_typeof(e.value)<>'boolean')
 THEN RAISE EXCEPTION 'Invalid navigation flags' USING errcode='22023';END IF;
 RETURN jsonb_build_object('app_name',v_name,'timezone',v_zone,'navigation',v_nav);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_normalize_system_settings(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_system_settings_save(p_token text,p_expected_revision bigint,p_settings jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_name text; v_zone text; v_nav jsonb; v_old jsonb; v_new jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 p_settings:=private.crm_normalize_system_settings(p_settings);
 v_name:=p_settings->>'app_name';v_zone:=p_settings->>'timezone';v_nav:=p_settings->'navigation';
 v_old:=private.crm_system_settings_snapshot();
 UPDATE private.crm_system_settings SET app_name=v_name,timezone=v_zone,show_legacy_tasks=(v_nav->>'legacy_tasks')::boolean,show_catalog=(v_nav->>'catalog')::boolean,show_storage=(v_nav->>'storage')::boolean,show_analytics=(v_nav->>'analytics')::boolean WHERE singleton;
 v_new:=private.crm_system_settings_snapshot();
 v_revision:=p_expected_revision;
 IF v_new IS DISTINCT FROM v_old THEN v_revision:=private.e1_admin_record(v_actor,'system.settings.save','system',v_old,v_new);END IF;
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_save(text,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_save(text,bigint,jsonb) TO service_role;
