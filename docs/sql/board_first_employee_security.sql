-- Owner-bound security state of existing employees. Does not create or activate accounts.
CREATE FUNCTION public.local_crm_employee_security_get(p_token text,p_user uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_state jsonb;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 v_actor:=private.e1_admin_guard(p_token,v_revision);
 IF NOT private.crm_acl_owner(v_actor) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 SELECT jsonb_build_object('active',p.active,'failed_logins',u.failed_logins,'locked_until',u.locked_until,
 'permanently_locked',u.locked_permanently,'lock_started_at',u.lock_started_at,
 'password_changed_at',u.password_changed_at)
 INTO v_state FROM public.app_users u JOIN public.profiles p ON p.id=u.id
 WHERE u.id=p_user AND p.role<>'superuser' AND u.id<>v_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'state',v_state,
 'is_locked',coalesce((v_state->>'permanently_locked')::boolean,false)
 OR coalesce((v_state->>'locked_until')::timestamptz>now(),false));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_security_get(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_security_get(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_employee_security_set(p_token text,p_expected_revision bigint,p_user uuid,p_expected jsonb,p_action text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_u public.app_users%ROWTYPE; v_p public.profiles%ROWTYPE;
 v_old jsonb; v_next jsonb; v_revision bigint; v_locked boolean;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT private.crm_acl_owner(v_actor) OR p_user IS NULL OR p_user=v_actor
 THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('lock','unlock')
 THEN RAISE EXCEPTION 'Invalid security action' USING errcode='22023'; END IF;
 SELECT * INTO v_u FROM public.app_users WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 SELECT * INTO v_p FROM public.profiles WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR v_p.role='superuser' THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 v_old:=jsonb_build_object('active',v_p.active,'failed_logins',v_u.failed_logins,'locked_until',v_u.locked_until,
 'permanently_locked',v_u.locked_permanently,'lock_started_at',v_u.lock_started_at,'password_changed_at',v_u.password_changed_at);
 IF p_expected IS DISTINCT FROM v_old THEN RAISE EXCEPTION 'Employee security revision conflict' USING errcode='40001'; END IF;
 v_locked:=v_u.locked_permanently OR coalesce(v_u.locked_until>now(),false);
 IF (p_action='unlock' AND NOT v_locked) OR (p_action='lock' AND v_u.locked_permanently)
 THEN RETURN jsonb_build_object('configuration_revision',p_expected_revision::text,'changed',false); END IF;
 IF p_action='lock' THEN
  UPDATE public.app_users SET locked_permanently=true,locked_until=NULL,lock_started_at=now() WHERE id=p_user;
 ELSE
  UPDATE public.app_users SET locked_permanently=false,locked_until=NULL,lock_started_at=NULL,failed_logins=0 WHERE id=p_user;
 END IF;
 -- Both operations revoke existing sessions; neither changes profiles.active or role.
 UPDATE private.app_sessions SET revoked_at=now() WHERE user_id=p_user AND revoked_at IS NULL;
 SELECT jsonb_build_object('active',v_p.active,'failed_logins',u.failed_logins,'locked_until',u.locked_until,
 'permanently_locked',u.locked_permanently,'lock_started_at',u.lock_started_at) INTO v_next
 FROM public.app_users u WHERE u.id=p_user;
 v_revision:=private.e1_admin_record(v_actor,'employee.security.'||p_action,p_user::text,v_old-'password_changed_at',v_next);
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_security_set(text,bigint,uuid,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_security_set(text,bigint,uuid,jsonb,text) TO service_role;
