-- Structural fixture only: account issuance is stubbed, no real login or secret.
-- Full authentication acceptance must run separately on a disposable instance.
CREATE FUNCTION private.issue_local_account(p_login text,p_password text,p_name text,p_telegram text)
RETURNS uuid LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE v_id uuid:=gen_random_uuid();
BEGIN
 INSERT INTO public.app_users(id) VALUES(v_id);
 INSERT INTO public.profiles(id,role,active,full_name) VALUES(v_id,'pending',true,p_name);
 RETURN v_id;
END;
$f$;
\ir employee-onboarding.candidate.sql
DO $test$
DECLARE rev bigint; employee_id uuid; owner_id uuid; v jsonb; role_id text;
BEGIN
 SELECT a.revision,a.owner_id INTO rev,owner_id FROM private.e1_admin_state a WHERE singleton;
 v:=public.local_crm_employee_create('fixture-token-3',rev,'onboard_fixture','Onboarding fixture',repeat('x',12));
 employee_id:=(v->>'id')::uuid;rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=employee_id AND role='pending' AND NOT active)
 OR v->>'configuration_revision' IS DISTINCT FROM rev::text OR v ? 'password' THEN RAISE EXCEPTION 'inactive onboarding'; END IF;
 BEGIN
 PERFORM public.local_crm_employee_active_set('fixture-token-3',rev,employee_id,true); RAISE EXCEPTION 'pending activation allowed'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_employee_create('fixture-token-3',rev-1,'stale_fixture','Stale fixture',repeat('x',12)); RAISE EXCEPTION 'stale creation'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_employee_create('fixture-token-3',rev,'short_fixture','Short fixture','x'); RAISE EXCEPTION 'invalid password length'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_role_create('fixture-token-3',rev,'Onboarding fixture role');role_id:=v#>>'{role,slug}';rev:=rev+1;
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,employee_id,role_id);rev:=rev+1;
 IF (SELECT active FROM public.profiles WHERE id=employee_id) THEN RAISE EXCEPTION 'role activates employee'; END IF;
 PERFORM public.local_crm_employee_active_set('fixture-token-3',rev,employee_id,true);rev:=rev+1;
 IF NOT (SELECT active FROM public.profiles WHERE id=employee_id) THEN RAISE EXCEPTION 'activation failed'; END IF;
 -- Synthetic session metadata only, not a real authentication test.
 INSERT INTO private.app_sessions(token_digest,user_id,expires_at)
 VALUES(encode(extensions.digest('onboarding-fixture-session','sha256'),'hex'),employee_id,now()+interval '1 hour');
 IF private.local_actor('onboarding-fixture-session') IS DISTINCT FROM employee_id THEN RAISE EXCEPTION 'fixture session not active'; END IF;
 BEGIN
 PERFORM public.local_crm_employee_active_set('onboarding-fixture-session',rev,employee_id,false); RAISE EXCEPTION 'nonowner mutation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 v:=public.local_crm_employee_active_set('fixture-token-3',rev,employee_id,true);
 IF v->>'changed' IS DISTINCT FROM 'false' OR v->>'configuration_revision' IS DISTINCT FROM rev::text THEN RAISE EXCEPTION 'no-op revision'; END IF;

 BEGIN
 PERFORM public.local_crm_employee_active_set('fixture-token-3',rev,owner_id,false); RAISE EXCEPTION 'owner deactivated'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_employee_active_set('fixture-token-3',rev,employee_id,false);rev:=rev+1;
 IF (SELECT active FROM public.profiles WHERE id=employee_id) THEN RAISE EXCEPTION 'deactivation failed'; END IF;
 IF private.local_actor('onboarding-fixture-session') IS NOT NULL OR EXISTS(SELECT 1 FROM private.app_sessions WHERE user_id=employee_id AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'deactivation did not revoke session'; END IF;

 UPDATE public.app_users SET locked_permanently=true WHERE id=employee_id;
 BEGIN
 PERFORM public.local_crm_employee_active_set('fixture-token-3',rev,employee_id,true); RAISE EXCEPTION 'locked activation'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 IF (SELECT revision FROM private.e1_admin_state WHERE singleton)<>rev OR EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=role_id) OR EXISTS(SELECT 1 FROM public.app_role_permissions WHERE role_slug=role_id) THEN RAISE EXCEPTION 'unexpected access or revision'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_employee_create','local_crm_employee_active_set') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'ACL'; END IF;
END $test$;
SELECT 'onboarding structural assertions passed; real login not covered' AS result;
