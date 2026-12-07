-- Canonical owner-only onboarding. Reuse existing local authentication.
-- No seeded accounts, no password in receipts or audit.
CREATE FUNCTION public.local_crm_employee_create(p_token text,p_expected_revision bigint,p_login text,p_name text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_id uuid; v_rev bigint; v_login text:=lower(btrim(p_login)); v_name text:=btrim(p_name);
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF v_login IS NULL OR v_login !~ '^[a-z][a-z0-9_.-]{2,39}$' OR v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 160
 OR p_password IS NULL OR length(p_password) NOT BETWEEN 12 AND 256
 THEN RAISE EXCEPTION 'Invalid employee credentials' USING errcode='22023'; END IF;
 v_id:=private.issue_local_account(v_login,p_password,v_name,'');
 UPDATE public.profiles SET active=false WHERE id=v_id AND role='pending';
 IF NOT FOUND THEN RAISE EXCEPTION 'Initial employee profile unavailable' USING errcode='55000'; END IF;
 v_rev:=private.e1_admin_record(v_actor,'employee.create',v_id::text,'null'::jsonb,
 jsonb_build_object('role','pending','active',false));
 RETURN jsonb_build_object('id',v_id,'configuration_revision',v_rev::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_create(text,bigint,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_create(text,bigint,text,text,text) TO service_role;

CREATE FUNCTION public.local_crm_employee_active_set(p_token text,p_expected_revision bigint,p_user uuid,p_active boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_rev bigint; v_old boolean; v_role text; v_locked boolean;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_user IS NULL OR p_user=v_actor THEN RAISE EXCEPTION 'Protected employee' USING errcode='42501'; END IF;
 IF p_active IS NULL THEN RAISE EXCEPTION 'Invalid account state' USING errcode='22023'; END IF;
 SELECT locked_permanently OR coalesce(locked_until>now(),false) INTO v_locked FROM public.app_users WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown employee' USING errcode='22023'; END IF;
 SELECT active,role INTO v_old,v_role FROM public.profiles WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR v_role='superuser' THEN RAISE EXCEPTION 'Protected employee' USING errcode='42501'; END IF;
 IF p_active AND (v_locked OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=v_role AND active AND NOT is_system AND slug NOT IN ('pending','superuser')))
 THEN RAISE EXCEPTION 'Employee activation requires active business role and unlocked account' USING errcode='55000'; END IF;
 IF v_old IS NOT DISTINCT FROM p_active THEN RETURN jsonb_build_object('configuration_revision',p_expected_revision::text,'changed',false); END IF;
 UPDATE public.profiles SET active=p_active WHERE id=p_user;
 UPDATE private.app_sessions SET revoked_at=now() WHERE user_id=p_user AND revoked_at IS NULL;
 v_rev:=private.e1_admin_record(v_actor,'employee.active.set',p_user::text,jsonb_build_object('active',v_old),jsonb_build_object('active',p_active));
 RETURN jsonb_build_object('configuration_revision',v_rev::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_active_set(text,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_active_set(text,bigint,uuid,boolean) TO service_role;
