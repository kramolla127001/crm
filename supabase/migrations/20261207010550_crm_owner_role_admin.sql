BEGIN;
-- Owner-only configurable role administration for the canonical request model.
-- The four exposed operations have implemented server handlers. Other catalog
-- definitions remain metadata until their corresponding operations exist.
CREATE FUNCTION private.crm_role_supported_operations()
RETURNS text[] LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition']::text[]; $f$;
REVOKE ALL ON FUNCTION private.crm_role_supported_operations() FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_role_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('slug',r.slug,'name',r.name,'active',r.active,
 'grants',coalesce((SELECT jsonb_agg(jsonb_build_object('key',g.permission_key,
 'scopes',coalesce((SELECT jsonb_agg(s.scope ORDER BY s.scope) FROM private.e1_task_permission_scopes s WHERE s.role_slug=r.slug AND s.permission_key=g.permission_key),'[]'::jsonb),
 'processes',coalesce((SELECT jsonb_agg(p.process_id ORDER BY p.process_id) FROM private.e1_task_permission_processes p WHERE p.role_slug=r.slug AND p.permission_key=g.permission_key),'[]'::jsonb))
 ORDER BY g.permission_key) FROM private.e1_role_permissions g WHERE g.role_slug=r.slug),'[]'::jsonb))
 ORDER BY r.name,r.slug) FROM public.app_roles r WHERE NOT r.is_system),'[]'::jsonb),
 'operations',coalesce((SELECT jsonb_agg(jsonb_build_object('key',p.key,'label',p.label,'group',p.group_name,
 'scopes',CASE WHEN p.key='tasks.create' THEN '["created","team","department","process","all"]'::jsonb
 ELSE '["created","assigned","team","department","process","all"]'::jsonb END)
 ORDER BY array_position(private.crm_role_supported_operations(),p.key)) FROM public.app_permissions p
 WHERE p.key=ANY(private.crm_role_supported_operations())),'[]'::jsonb),
 'processes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'active',p.active)
 ORDER BY p.name,p.id) FROM private.e1_processes p),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_role_admin_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_role_admin_get(text) TO service_role;

CREATE FUNCTION public.local_crm_role_grant_set(p_token text,p_expected_revision bigint,p_role text,p_key text,p_scopes text[],p_processes uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint;
BEGIN
 PERFORM private.e1_admin_guard(p_token,p_expected_revision);
 IF p_key IS NULL OR NOT(p_key=ANY(private.crm_role_supported_operations()))
 THEN RAISE EXCEPTION 'Unsupported canonical operation' USING errcode='22023'; END IF;
 IF cardinality(p_scopes)>6 OR cardinality(p_processes)>256 THEN RAISE EXCEPTION 'Scope limit' USING errcode='22023'; END IF;
 v_revision:=private.e1_admin_set_task_grant(p_token,p_expected_revision,p_role,p_key,p_scopes,p_processes);
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_role_grant_set(text,bigint,text,text,text[],uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_role_grant_set(text,bigint,text,text,text[],uuid[]) TO service_role;

CREATE FUNCTION public.local_crm_role_rename(p_token text,p_expected_revision bigint,p_role text,p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old text; v_name text; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 v_name:=btrim(p_name);
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'Invalid role name' USING errcode='22023'; END IF;
 SELECT name INTO v_old FROM public.app_roles WHERE slug=p_role AND NOT is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 IF EXISTS(SELECT 1 FROM public.app_roles WHERE NOT is_system AND slug<>p_role AND lower(btrim(name))=lower(v_name))
 THEN RAISE EXCEPTION 'Role name already exists' USING errcode='23505'; END IF;
 UPDATE public.app_roles SET name=v_name WHERE slug=p_role;
 v_revision:=private.e1_admin_record(v_actor,'role.rename',p_role,jsonb_build_object('name',v_old),jsonb_build_object('name',v_name));
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_role_rename(text,bigint,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_role_rename(text,bigint,text,text) TO service_role;

COMMIT;