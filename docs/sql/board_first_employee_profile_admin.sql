-- Owner-bound employee profile administration. No account creation/activation.
-- Read and write only the five explicitly editable fields; never return secrets.
CREATE FUNCTION public.local_crm_employee_profile_get(p_token text,p_user uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_values jsonb; v_protected boolean;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 v_actor:=private.e1_admin_guard(p_token,v_revision);
 IF NOT private.crm_acl_owner(v_actor) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 SELECT jsonb_build_object('login',u.login,'name',u.full_name,'telegram',u.telegram,
 'telegram_id',u.telegram_id,'scroll_mode',p.kanban_scroll_mode),p.role='superuser'
 INTO v_values,v_protected FROM public.app_users u JOIN public.profiles p ON p.id=u.id WHERE u.id=p_user;
 IF NOT FOUND OR (v_protected AND p_user<>v_actor) THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 RETURN jsonb_build_object('id',p_user,'protected',p_user=v_actor OR v_protected,
 'configuration_revision',v_revision::text,'values',v_values);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_profile_get(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_profile_get(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_employee_profile_set(p_token text,p_expected_revision bigint,p_user uuid,
 p_expected jsonb,p_login text,p_name text,p_telegram text,p_telegram_id text,p_scroll_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_u public.app_users%ROWTYPE; v_p public.profiles%ROWTYPE;
 v_login text:=lower(btrim(p_login)); v_name text:=btrim(p_name); v_telegram text:=btrim(p_telegram);
 v_telegram_id text:=nullif(btrim(p_telegram_id),''); v_old jsonb; v_new jsonb; v_fields jsonb;
 v_revision bigint; v_revoke boolean; v_drift boolean;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT private.crm_acl_owner(v_actor) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 IF v_login IS NULL OR v_login !~ '^[a-z][a-z0-9_.-]{2,39}$' OR v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 160
 OR v_telegram IS NULL OR length(v_telegram)>100 OR (v_telegram_id IS NOT NULL AND v_telegram_id !~ '^[1-9][0-9]{0,19}$')
 OR p_scroll_mode IS NULL OR p_scroll_mode NOT IN ('columns','page')
 THEN RAISE EXCEPTION 'Invalid employee profile' USING errcode='22023'; END IF;
 SELECT * INTO v_u FROM public.app_users WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 SELECT * INTO v_p FROM public.profiles WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR (v_p.role='superuser' AND p_user<>v_actor)
 THEN RAISE EXCEPTION 'Protected or unknown employee' USING errcode='42501'; END IF;
 IF p_user=v_actor AND v_login IS DISTINCT FROM v_u.login THEN
 RAISE EXCEPTION 'Owner login protected' USING errcode='42501'; END IF;
 v_old:=jsonb_build_object('login',v_u.login,'name',v_u.full_name,'telegram',v_u.telegram,'telegram_id',v_u.telegram_id,'scroll_mode',v_p.kanban_scroll_mode);
 -- Self-profile changes may not advance the global configuration revision.
 IF p_expected IS DISTINCT FROM v_old THEN RAISE EXCEPTION 'Employee profile revision conflict' USING errcode='40001'; END IF;
 v_new:=jsonb_build_object('login',v_login,'name',v_name,'telegram',v_telegram,'telegram_id',v_telegram_id,'scroll_mode',p_scroll_mode);
 v_drift:=v_p.full_name IS DISTINCT FROM v_name OR v_p.telegram IS DISTINCT FROM v_telegram OR v_p.telegram_id IS DISTINCT FROM v_telegram_id;
 IF v_old=v_new AND NOT v_drift THEN RETURN jsonb_build_object('configuration_revision',p_expected_revision::text,'changed',false); END IF;
 v_revoke:=p_user<>v_actor AND (v_login IS DISTINCT FROM v_u.login OR v_telegram_id IS DISTINCT FROM v_u.telegram_id);
 UPDATE public.app_users SET login=v_login,full_name=v_name,telegram=v_telegram,telegram_id=v_telegram_id WHERE id=p_user;
 UPDATE public.profiles SET full_name=v_name,telegram=v_telegram,telegram_id=v_telegram_id,kanban_scroll_mode=p_scroll_mode WHERE id=p_user;
 IF v_revoke THEN UPDATE private.app_sessions SET revoked_at=now() WHERE user_id=p_user AND revoked_at IS NULL; END IF;
 SELECT coalesce(jsonb_agg(k ORDER BY k),'[]'::jsonb) INTO v_fields FROM jsonb_object_keys(v_new) AS keys(k) WHERE v_old->k IS DISTINCT FROM v_new->k;
 -- Audit records the affected field names, not personal data or credentials.
 v_revision:=private.e1_admin_record(v_actor,'employee.profile.set',p_user::text,'null'::jsonb,
 jsonb_build_object('fields',v_fields,'profile_synchronized',v_drift,'sessions_revoked',v_revoke));
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_employee_profile_set(text,bigint,uuid,jsonb,text,text,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_employee_profile_set(text,bigint,uuid,jsonb,text,text,text,text,text) TO service_role;
