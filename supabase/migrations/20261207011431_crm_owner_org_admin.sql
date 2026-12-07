BEGIN;
-- Owner-only organization configuration; no seed data or account activation.
CREATE FUNCTION public.local_crm_org_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint; v_owner uuid;
BEGIN
 SELECT revision,owner_id INTO v_revision,v_owner FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'departments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active) ORDER BY name,id) FROM private.e1_departments),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'department_id',department_id,'name',name,'active',active) ORDER BY name,id) FROM private.e1_teams),'[]'::jsonb),
 'memberships',coalesce((SELECT jsonb_agg(jsonb_build_object('kind',m.kind,'unit_id',m.unit_id,'user_id',m.user_id,'active',m.active) ORDER BY m.kind,m.unit_id,m.user_id)
 FROM (SELECT 'department'::text kind,department_id unit_id,user_id,active FROM private.e1_department_members
 UNION ALL SELECT 'team',team_id,user_id,active FROM private.e1_team_members) m),'[]'::jsonb),
 'employees',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',p.full_name,'role',p.role,'active',p.active,
 'protected',p.id=v_owner OR p.role='superuser','locked',u.locked_permanently OR coalesce(u.locked_until>now(),false)) ORDER BY p.full_name,p.id)
 FROM public.profiles p JOIN public.app_users u ON u.id=p.id),'[]'::jsonb),
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('slug',slug,'name',name,'active',active) ORDER BY name,slug)
 FROM public.app_roles WHERE NOT is_system AND slug NOT IN ('superuser','pending')),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_org_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_org_get(text) TO service_role;

-- Create or rename, never move teams to another department in this operation.
CREATE FUNCTION public.local_crm_org_unit_save(p_token text,p_expected_revision bigint,p_kind text,p_unit uuid,p_department uuid,p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_id uuid:=p_unit; v_name text:=btrim(p_name); v_old text; v_parent uuid; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Invalid unit name' USING errcode='22023'; END IF;
 IF p_kind='department' THEN
  IF p_department IS NOT NULL THEN RAISE EXCEPTION 'Department cannot have parent' USING errcode='22023'; END IF;
  IF EXISTS(SELECT 1 FROM private.e1_departments WHERE lower(btrim(name))=lower(v_name) AND id IS DISTINCT FROM p_unit) THEN RAISE EXCEPTION 'Duplicate unit name' USING errcode='23505'; END IF;
  IF v_id IS NULL THEN
   v_id:=gen_random_uuid(); INSERT INTO private.e1_departments(id,name) VALUES(v_id,v_name);
  ELSE
   SELECT name INTO v_old FROM private.e1_departments WHERE id=v_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Unknown department' USING errcode='22023'; END IF;
   UPDATE private.e1_departments SET name=v_name WHERE id=v_id;
  END IF;
 ELSIF p_kind='team' THEN
  IF NOT EXISTS(SELECT 1 FROM private.e1_departments WHERE id=p_department AND active) THEN RAISE EXCEPTION 'Invalid parent department' USING errcode='22023'; END IF;
  IF EXISTS(SELECT 1 FROM private.e1_teams WHERE department_id=p_department AND lower(btrim(name))=lower(v_name) AND id IS DISTINCT FROM p_unit) THEN RAISE EXCEPTION 'Duplicate unit name' USING errcode='23505'; END IF;
  IF v_id IS NULL THEN
   v_id:=gen_random_uuid(); INSERT INTO private.e1_teams(id,department_id,name) VALUES(v_id,p_department,v_name);
  ELSE
   SELECT name,department_id INTO v_old,v_parent FROM private.e1_teams WHERE id=v_id FOR UPDATE;
   IF NOT FOUND OR v_parent IS DISTINCT FROM p_department THEN RAISE EXCEPTION 'Unknown team or parent mismatch' USING errcode='22023'; END IF;
   UPDATE private.e1_teams SET name=v_name WHERE id=v_id;
  END IF;
 ELSE RAISE EXCEPTION 'Invalid unit kind' USING errcode='22023'; END IF;
 v_revision:=private.e1_admin_record(v_actor,'org.unit.save',p_kind||':'||v_id::text,
 jsonb_build_object('name',v_old),jsonb_build_object('name',v_name,'department_id',p_department));
 RETURN jsonb_build_object('id',v_id,'configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_org_unit_save(text,bigint,text,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_org_unit_save(text,bigint,text,uuid,uuid,text) TO service_role;

CREATE FUNCTION public.local_crm_org_membership_set(p_token text,p_expected_revision bigint,p_kind text,p_unit uuid,p_user uuid,p_active boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_user=v_actor OR NOT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_users u ON u.id=p.id WHERE p.id=p_user AND p.role<>'superuser')
 THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 v_revision:=private.e1_admin_set_membership(p_token,p_expected_revision,p_kind,p_unit,p_user,p_active);
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_org_membership_set(text,bigint,text,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_org_membership_set(text,bigint,text,uuid,uuid,boolean) TO service_role;

-- Assignment never creates accounts, changes active status, unlocks accounts,
-- assigns system privileges, or grants any permission to the role itself.
-- NULL explicitly removes the business role via the protected pending role.
CREATE FUNCTION public.local_crm_employee_role_set(p_token text,p_expected_revision bigint,p_user uuid,p_role text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old text; v_role text:=coalesce(p_role,'pending'); v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_user IS NULL OR p_user=v_actor THEN RAISE EXCEPTION 'Protected employee' USING errcode='42501'; END IF;
 -- Lock account before profile, matching account security/login order.
 PERFORM 1 FROM public.app_users WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown employee' USING errcode='22023'; END IF;
 SELECT role INTO v_old FROM public.profiles WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR v_old='superuser' THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 IF p_role IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=p_role AND active AND NOT is_system AND slug NOT IN ('superuser','pending'))
 THEN RAISE EXCEPTION 'Invalid business role' USING errcode='22023'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=v_role) THEN RAISE EXCEPTION 'Role unavailable' USING errcode='22023'; END IF;
 IF v_old IS DISTINCT FROM v_role THEN
  UPDATE public.profiles SET role=v_role WHERE id=p_user;
  UPDATE private.app_sessions SET revoked_at=now() WHERE user_id=p_user AND revoked_at IS NULL;
 END IF;
 v_revision:=private.e1_admin_record(v_actor,'employee.role.set',p_user::text,jsonb_build_object('role',v_old),jsonb_build_object('role',v_role));
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_role_set(text,bigint,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_role_set(text,bigint,uuid,text) TO service_role;

COMMIT;