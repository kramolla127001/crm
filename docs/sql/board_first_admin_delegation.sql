-- First scoped administrative capability. No employee receives a grant or scope here.
-- Only changing a non-administrator's display/full name is delegated.
INSERT INTO public.app_permissions(key,label,group_name)
VALUES('admin.employee_name.edit','Редактирование ФИО сотрудников (с назначенной областью)','Администрирование');

CREATE OR REPLACE FUNCTION private.crm_global_permission_keys()
RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path=''
AS $f$
 SELECT ARRAY['catalog.view','catalog.create','catalog.edit','catalog.delete','storage.view','storage.manage',
 'analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards','staff.view',
 'profile.edit_self','profile.change_password','admin.employee_name.edit']::text[];
$f$;
REVOKE ALL ON FUNCTION private.crm_global_permission_keys() FROM PUBLIC,anon,authenticated,service_role;

CREATE TABLE private.crm_admin_employee_scopes (
 delegate_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
 target_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
 operation text NOT NULL CHECK(operation='admin.employee_name.edit'),
 PRIMARY KEY(delegate_id,target_id,operation),
 CHECK(delegate_id<>target_id)
);
ALTER TABLE private.crm_admin_employee_scopes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_admin_employee_scopes FROM PUBLIC,anon,authenticated,service_role;
CREATE INDEX crm_admin_employee_scopes_target_idx ON private.crm_admin_employee_scopes(target_id);

-- Exclude owner/system accounts even when inactive or locked.
CREATE FUNCTION private.crm_admin_scope_person(p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_users u ON u.id=p.id
 JOIN public.app_roles r ON r.slug=p.role WHERE p.id=p_user AND NOT r.is_system
 AND p.role NOT IN ('superuser','pending')
 AND NOT EXISTS(SELECT 1 FROM private.e1_admin_state s WHERE s.singleton AND s.owner_id=p.id));
$f$;
REVOKE ALL ON FUNCTION private.crm_admin_scope_person(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- A potentially administrative account is not a delegated target, even when
-- its current effective permission is denied or its account is inactive.
CREATE FUNCTION private.crm_admin_scope_target(p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT private.crm_admin_scope_person(p_user) AND NOT EXISTS(
  SELECT 1 FROM public.profiles p JOIN public.app_role_permissions g ON g.role_slug=p.role
  WHERE p.id=p_user AND g.permission_key LIKE 'admin.%'
 ) AND NOT EXISTS(
  SELECT 1 FROM private.crm_global_permission_overrides o
  WHERE o.user_id=p_user AND o.allowed AND o.permission_key LIKE 'admin.%'
 ) AND NOT EXISTS(
  SELECT 1 FROM private.crm_admin_employee_scopes s WHERE s.delegate_id=p_user
 );
$f$;
REVOKE ALL ON FUNCTION private.crm_admin_scope_target(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_admin_scope_allowed(p_actor uuid,p_target uuid,p_operation text)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT coalesce(p_actor<>p_target AND p_operation='admin.employee_name.edit'
 AND private.crm_admin_scope_person(p_actor)
 AND private.crm_global_allowed(p_actor,p_operation)
 AND private.crm_admin_scope_target(p_target)
 AND EXISTS(SELECT 1 FROM private.crm_admin_employee_scopes s
  WHERE s.delegate_id=p_actor AND s.target_id=p_target AND s.operation=p_operation),false);
$f$;
REVOKE ALL ON FUNCTION private.crm_admin_scope_allowed(uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;

-- Owner configures explicit employee scope independently of global permissions.
CREATE FUNCTION public.local_crm_admin_scope_get(p_token text,p_delegate uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 v_actor:=private.e1_admin_guard(p_token,v_revision);
 IF NOT private.crm_acl_owner(v_actor) OR p_delegate=v_actor
 OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=p_delegate AND p.role<>'superuser')
 THEN RAISE EXCEPTION 'Protected or unknown delegate' USING errcode='42501'; END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'delegate_eligible',private.crm_admin_scope_person(p_delegate),
 'capability_effective',private.crm_global_allowed(p_delegate,'admin.employee_name.edit'),
 'targets',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,
 'name',p.full_name,'eligible',private.crm_admin_scope_target(p.id),'assigned',s.delegate_id IS NOT NULL,
 'effective',private.crm_admin_scope_allowed(p_delegate,p.id,'admin.employee_name.edit')) ORDER BY p.full_name,p.id)
 FROM public.profiles p LEFT JOIN private.crm_admin_employee_scopes s
 ON s.delegate_id=p_delegate AND s.target_id=p.id AND s.operation='admin.employee_name.edit'
 WHERE p.id<>p_delegate AND (private.crm_admin_scope_target(p.id) OR s.delegate_id IS NOT NULL)),'[]'::jsonb));
END;
$f$;
CREATE FUNCTION public.local_crm_admin_scope_set(p_token text,p_expected_revision bigint,p_delegate uuid,p_target uuid,p_allowed boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old boolean; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT private.crm_acl_owner(v_actor) OR p_delegate IS NULL OR p_target IS NULL
 OR p_delegate=p_target OR p_delegate=v_actor OR p_target=v_actor OR p_allowed IS NULL
 THEN RAISE EXCEPTION 'Protected or invalid administrative scope' USING errcode='42501'; END IF;
 IF p_allowed AND (NOT private.crm_admin_scope_person(p_delegate) OR NOT private.crm_admin_scope_target(p_target))
 THEN RAISE EXCEPTION 'Protected or invalid administrative scope' USING errcode='42501'; END IF;
 SELECT EXISTS(SELECT 1 FROM private.crm_admin_employee_scopes
 WHERE delegate_id=p_delegate AND target_id=p_target AND operation='admin.employee_name.edit') INTO v_old;
 IF p_allowed=v_old THEN RETURN jsonb_build_object('configuration_revision',p_expected_revision::text,'changed',false); END IF;
 IF p_allowed THEN
  INSERT INTO private.crm_admin_employee_scopes(delegate_id,target_id,operation)
  VALUES(p_delegate,p_target,'admin.employee_name.edit');
 ELSE
  DELETE FROM private.crm_admin_employee_scopes WHERE delegate_id=p_delegate AND target_id=p_target AND operation='admin.employee_name.edit';
 END IF;
 v_revision:=private.e1_admin_record(v_actor,'admin.employee_scope.set',p_delegate::text||':'||p_target::text,
 jsonb_build_object('operation','admin.employee_name.edit','allowed',v_old),
 jsonb_build_object('operation','admin.employee_name.edit','allowed',p_allowed));
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'changed',true);
END;
$f$;

-- Delegated workspace only exposes names in the caller's effective scope.
CREATE FUNCTION public.local_crm_admin_employee_names(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton FOR SHARE;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL OR NOT private.crm_admin_scope_person(v_actor)
 OR NOT private.crm_global_allowed(v_actor,'admin.employee_name.edit')
 THEN RAISE EXCEPTION 'Delegated capability required' USING errcode='42501'; END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'items',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',u.full_name,
 'synchronized',p.full_name=u.full_name) ORDER BY u.full_name,p.id)
 FROM private.crm_admin_employee_scopes s JOIN public.profiles p ON p.id=s.target_id
 JOIN public.app_users u ON u.id=p.id WHERE s.delegate_id=v_actor
 AND s.operation='admin.employee_name.edit'
 AND private.crm_admin_scope_allowed(v_actor,p.id,s.operation)),'[]'::jsonb));
END;
$f$;
CREATE FUNCTION public.local_crm_admin_employee_name_set(p_token text,p_expected_revision bigint,p_target uuid,p_expected_name text,p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_account_name text; v_profile_name text; v_name text:=btrim(p_name);
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton FOR UPDATE;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL OR NOT private.crm_admin_scope_allowed(v_actor,p_target,'admin.employee_name.edit')
 THEN RAISE EXCEPTION 'Delegated scope required' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_revision THEN RAISE EXCEPTION 'Configuration revision conflict' USING errcode='40001'; END IF;
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 160 THEN RAISE EXCEPTION 'Invalid full name' USING errcode='22023'; END IF;
 SELECT full_name INTO v_account_name FROM public.app_users WHERE id=p_target FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Delegated scope required' USING errcode='42501'; END IF;
 SELECT full_name INTO v_profile_name FROM public.profiles WHERE id=p_target FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_admin_scope_allowed(v_actor,p_target,'admin.employee_name.edit')
 THEN RAISE EXCEPTION 'Delegated scope required' USING errcode='42501'; END IF;
 IF v_account_name IS DISTINCT FROM p_expected_name OR v_profile_name IS DISTINCT FROM p_expected_name
 THEN RAISE EXCEPTION 'Employee profile revision conflict' USING errcode='40001'; END IF;
 IF v_name=v_account_name THEN RETURN jsonb_build_object('configuration_revision',v_revision::text,'changed',false); END IF;
 UPDATE public.app_users SET full_name=v_name WHERE id=p_target;
 UPDATE public.profiles SET full_name=v_name WHERE id=p_target;
 v_revision:=private.e1_admin_record(v_actor,'admin.employee_name.set',p_target::text,'null'::jsonb,
 jsonb_build_object('fields',jsonb_build_array('full_name')));
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_admin_scope_get(text,uuid),public.local_crm_admin_scope_set(text,bigint,uuid,uuid,boolean),
 public.local_crm_admin_employee_names(text),public.local_crm_admin_employee_name_set(text,bigint,uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_admin_scope_get(text,uuid),public.local_crm_admin_scope_set(text,bigint,uuid,uuid,boolean),
 public.local_crm_admin_employee_names(text),public.local_crm_admin_employee_name_set(text,bigint,uuid,text,text) TO service_role;
