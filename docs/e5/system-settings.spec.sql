\ir system-settings.candidate.sql
DO $test$
DECLARE rev bigint; v jsonb; s jsonb; baseline jsonb; audits bigint;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 SELECT count(*) INTO audits FROM private.e1_admin_audit;
 baseline:=private.crm_system_settings_snapshot();
 IF baseline IS DISTINCT FROM '{"app_name":"CRM","timezone":"UTC","navigation":{"legacy_tasks":true,"catalog":true,"storage":true,"analytics":true}}'::jsonb THEN RAISE EXCEPTION 'Defaults'; END IF;
 s:='{"app_name":"  Synthetic CRM  ","timezone":"Europe/Amsterdam","navigation":{"legacy_tasks":false,"catalog":true,"storage":false,"analytics":true}}';
 SET LOCAL ROLE service_role;
 IF public.local_crm_system_settings_get('published-access-staff') IS DISTINCT FROM baseline THEN RAISE EXCEPTION 'Public authenticated projection';END IF;
 BEGIN PERFORM public.local_crm_system_settings_admin_get('published-access-staff');RAISE EXCEPTION 'Nonowner settings read';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('published-access-staff',rev,s);RAISE EXCEPTION 'Nonowner save';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_get('invalid');RAISE EXCEPTION 'Anonymous settings';EXCEPTION WHEN invalid_authorization_specification THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('fixture-token-3',rev-1,s);RAISE EXCEPTION 'Stale settings';EXCEPTION WHEN serialization_failure THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('fixture-token-3',rev,jsonb_set(s,'{timezone}','"Mars/Olympus"'));RAISE EXCEPTION 'Invalid timezone';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('fixture-token-3',rev,jsonb_set(s,'{navigation,storage}','null'));RAISE EXCEPTION 'Null navigation flag';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('fixture-token-3',rev,s||'{"unknown":true}');RAISE EXCEPTION 'Unknown property';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('fixture-token-3',rev,jsonb_set(s,'{navigation}','{"legacy_tasks":true}'));RAISE EXCEPTION 'Missing flags';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_system_settings_save('fixture-token-3',rev,jsonb_set(s,'{app_name}','"  "'));RAISE EXCEPTION 'Blank name';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_system_settings_save('fixture-token-3',rev,s);rev:=rev+1;
 IF v->>'app_name' IS DISTINCT FROM 'Synthetic CRM' OR v->>'timezone' IS DISTINCT FROM 'Europe/Amsterdam' OR v->>'configuration_revision' IS DISTINCT FROM rev::text OR v#>'{navigation,storage}' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'Settings roundtrip';END IF;
 IF public.local_crm_system_settings_get('published-access-staff') IS DISTINCT FROM (v-'configuration_revision') THEN RAISE EXCEPTION 'Authenticated presentation projection';END IF;
 IF public.local_crm_system_settings_admin_get('fixture-token-3') IS DISTINCT FROM v THEN RAISE EXCEPTION 'Owner readback';END IF;
 IF public.local_crm_system_settings_save('fixture-token-3',rev,v-'configuration_revision') IS DISTINCT FROM v THEN RAISE EXCEPTION 'No-op revision';END IF;
 v:=public.local_crm_admin_audit_list('fixture-token-3',NULL,1);
 IF v#>>'{items,0,action}' IS DISTINCT FROM 'system.settings.save' OR v#>>'{items,0,subject}' IS DISTINCT FROM 'system' THEN RAISE EXCEPTION 'Audit integration';END IF;
 RESET ROLE;
 IF (SELECT count(*) FROM private.e1_admin_audit)<>audits+1 OR (SELECT revision FROM private.e1_admin_state WHERE singleton)<>rev THEN RAISE EXCEPTION 'Audit or revision count';END IF;
 IF has_table_privilege('service_role','private.crm_system_settings','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('service_role','private.crm_system_settings_snapshot()','EXECUTE') OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname LIKE 'local_crm_system_settings_%' AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'Settings ACL';END IF;
END $test$;
SELECT 'E5 system settings owner write, session read, strict validation, revision and audit assertions passed' AS result;
