-- Test only; full previous E1/E2 fixtures required.
ALTER TABLE public.profiles ADD COLUMN full_name text NOT NULL DEFAULT 'Fixture employee';
\ir org-admin.candidate.sql
DO $test$
DECLARE rev bigint; d uuid; t uuid; staff uuid:='00000000-0000-4000-8000-000000000001'; v jsonb; was_active boolean;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 SELECT active INTO was_active FROM public.profiles WHERE id=staff;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'department',null,null,'Fixture department');d:=(v->>'id')::uuid;rev:=rev+1;
 v:=public.local_crm_org_unit_save('fixture-token-3',rev,'team',null,d,'Fixture team');t:=(v->>'id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_org_unit_save('fixture-token-3',rev,'team',t,d,'Renamed team');rev:=rev+1;
 PERFORM public.local_crm_org_membership_set('fixture-token-3',rev,'team',t,staff,true);rev:=rev+1;
 IF EXISTS(SELECT 1 FROM private.e1_department_members WHERE department_id=d AND user_id=staff) THEN RAISE EXCEPTION 'implicit department membership'; END IF;
 PERFORM public.local_crm_org_membership_set('fixture-token-3',rev,'department',d,staff,true);rev:=rev+1;
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,staff,'custom_b');rev:=rev+1;
 v:=public.local_crm_org_get('fixture-token-3');
 IF v->>'configuration_revision' IS DISTINCT FROM rev::text
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'employees') x WHERE x->>'id'=staff::text AND x->>'role'='custom_b')
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'teams') x WHERE x->>'id'=t::text AND x->>'name'='Renamed team')
 THEN RAISE EXCEPTION 'snapshot'; END IF;
 IF private.local_actor('fixture-token-1') IS NOT NULL THEN RAISE EXCEPTION 'old session active'; END IF;
 BEGIN
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,'00000000-0000-4000-8000-000000000003','custom_b'); RAISE EXCEPTION 'owner assignment allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,staff,'superuser'); RAISE EXCEPTION 'system role allowed'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_org_unit_save('fixture-token-3',rev-1,'department',null,null,'Stale'); RAISE EXCEPTION 'stale allowed'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_org_unit_save('fixture-token-3',rev,'department',null,null,'fixture department'); RAISE EXCEPTION 'duplicate allowed'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_org_get('fixture-token-2'); RAISE EXCEPTION 'nonowner read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_org_membership_set('fixture-token-3',rev,'team',t,staff,false);rev:=rev+1;
 PERFORM public.local_crm_employee_role_set('fixture-token-3',rev,staff,null);rev:=rev+1;
 IF (SELECT role FROM public.profiles WHERE id=staff) IS DISTINCT FROM 'pending' OR (SELECT active FROM public.profiles WHERE id=staff) IS DISTINCT FROM was_active THEN RAISE EXCEPTION 'pending or activation changed'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.e1_team_members WHERE team_id=t AND user_id=staff AND NOT active) OR NOT EXISTS(SELECT 1 FROM private.e1_department_members WHERE department_id=d AND user_id=staff AND active) THEN RAISE EXCEPTION 'membership revocation'; END IF;
 IF (SELECT count(*) FROM private.e1_admin_audit WHERE revision BETWEEN rev-7 AND rev)<>8 THEN RAISE EXCEPTION 'audit'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_org_get','local_crm_org_unit_save','local_crm_org_membership_set','local_crm_employee_role_set') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'ACL'; END IF;
END $test$;
SELECT 'organization admin assertions passed' AS result;
