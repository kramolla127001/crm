-- Complete owner employee administration with guarded credential reset.
-- No data mutation occurs when installing this migration.
CREATE FUNCTION public.local_crm_employee_password_reset(p_token text,p_expected_revision bigint,p_user uuid,p_expected jsonb,p_new_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_u public.app_users%ROWTYPE; v_p public.profiles%ROWTYPE;
 v_old jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT private.crm_acl_owner(v_actor) OR p_user IS NULL OR p_user=v_actor
 THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 IF p_new_password IS NULL OR length(p_new_password) NOT BETWEEN 12 AND 256
 THEN RAISE EXCEPTION 'Invalid password length' USING errcode='22023'; END IF;
 SELECT * INTO v_u FROM public.app_users WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 SELECT * INTO v_p FROM public.profiles WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR v_p.role='superuser' THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 v_old:=jsonb_build_object('active',v_p.active,'failed_logins',v_u.failed_logins,'locked_until',v_u.locked_until,
 'permanently_locked',v_u.locked_permanently,'lock_started_at',v_u.lock_started_at,'password_changed_at',v_u.password_changed_at);
 IF p_expected IS DISTINCT FROM v_old THEN RAISE EXCEPTION 'Employee security revision conflict' USING errcode='40001'; END IF;
 UPDATE public.app_users SET password_hash=extensions.crypt(encode(extensions.digest(p_new_password,'sha256'),'hex'),extensions.gen_salt('bf',12)),
 password_changed_at=now() WHERE id=p_user;
 UPDATE private.app_sessions SET revoked_at=now() WHERE user_id=p_user AND revoked_at IS NULL;
 -- Never record the credential or its hash. Preserve role, activity and lock state.
 v_revision:=private.e1_admin_record(v_actor,'employee.security.password_reset',p_user::text,'null'::jsonb,
 jsonb_build_object('password_reset',true,'sessions_revoked',true));
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_password_reset(text,bigint,uuid,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_password_reset(text,bigint,uuid,jsonb,text) TO service_role;

DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_employee_role_set(text,bigint,uuid,text)'::regprocedure) INTO STRICT def;
 anchor:=$old$DECLARE v_actor uuid; v_old text; v_role text:=coalesce(p_role,'pending'); v_revision bigint;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected role declaration'; END IF;
 def:=replace(def,anchor,$new$DECLARE v_actor uuid; v_old text; v_role text:=coalesce(p_role,'pending'); v_revision bigint; v_active boolean;$new$);
 anchor:=$old$SELECT role INTO v_old FROM public.profiles WHERE id=p_user FOR UPDATE;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected role lock'; END IF;
 def:=replace(def,anchor,$new$SELECT role,active INTO v_old,v_active FROM public.profiles WHERE id=p_user FOR UPDATE;$new$);
 anchor:=$old$IF p_role IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=p_role AND active AND NOT is_system AND slug NOT IN ('superuser','pending'))$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected role validation'; END IF;
 EXECUTE replace(def,anchor,$new$IF p_role IS NULL AND v_active THEN RAISE EXCEPTION 'Deactivate employee before removing business role' USING errcode='55000'; END IF;
 IF p_role IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=p_role AND active AND NOT is_system AND slug NOT IN ('superuser','pending'))$new$);
 SELECT pg_get_functiondef('public.local_crm_org_get(text)'::regprocedure) INTO STRICT def;
 anchor:=$old$'id',p.id,'name',p.full_name,'role',p.role,'active',p.active,$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected employee directory projection'; END IF;
 EXECUTE replace(def,anchor,$new$'id',p.id,'name',p.full_name,'login',u.login,'created_at',u.created_at,'role',p.role,'active',p.active,$new$);
END;
$migration$;
