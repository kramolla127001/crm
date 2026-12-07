-- Run after the isolated E2 editor fixture.
\ir role-create.candidate.sql
\ir role-admin-api.candidate.sql
DO $test$
DECLARE rev bigint; v jsonb; v_slug text; pr uuid;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 SELECT id INTO pr FROM private.e1_processes WHERE active ORDER BY id LIMIT 1;
 v:=public.local_crm_role_create('fixture-token-3',rev,'Role admin fixture');
 v_slug:=v#>>'{role,slug}'; rev:=rev+1;
 IF v->>'configuration_revision' IS DISTINCT FROM rev::text OR v_slug IS NULL THEN RAISE EXCEPTION 'create result'; END IF;
 v:=public.local_crm_role_admin_get('fixture-token-3');
 IF jsonb_array_length(v->'operations')<>4 OR v->>'configuration_revision' IS DISTINCT FROM rev::text
 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'roles') x WHERE x->>'slug'=v_slug AND x->'grants'='[]'::jsonb)
 THEN RAISE EXCEPTION 'admin metadata'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,v_slug,'requests.transition',ARRAY['created','assigned','team','department','process','all'],ARRAY[pr]);
 rev:=rev+1;
 v:=public.local_crm_role_admin_get('fixture-token-3');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'roles') x CROSS JOIN LATERAL jsonb_array_elements(x->'grants') g
 WHERE x->>'slug'=v_slug AND g->>'key'='requests.transition' AND jsonb_array_length(g->'scopes')=6 AND g->'processes'=jsonb_build_array(pr))
 THEN RAISE EXCEPTION 'grant readback'; END IF;
 BEGIN
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev-1,v_slug,'tasks.view_details',ARRAY['all'],ARRAY[]::uuid[]); RAISE EXCEPTION 'stale allowed';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,v_slug,'tasks.create',ARRAY['assigned'],ARRAY[]::uuid[]); RAISE EXCEPTION 'invalid create scope allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,v_slug,'tasks.delete',ARRAY['all'],ARRAY[]::uuid[]); RAISE EXCEPTION 'unsupported grant allowed';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,'superuser','tasks.view_details',ARRAY['all'],ARRAY[]::uuid[]); RAISE EXCEPTION 'protected role allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_role_admin_get('fixture-token-1'); RAISE EXCEPTION 'nonowner read allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_role_admin_get('invalid'); RAISE EXCEPTION 'invalid session allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_role_rename('fixture-token-3',rev,v_slug,'Renamed fixture');rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM public.app_roles WHERE app_roles.slug=v_slug AND name='Renamed fixture') THEN RAISE EXCEPTION 'rename failed'; END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,v_slug,'requests.transition',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 IF EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=v_slug) OR EXISTS(SELECT 1 FROM public.app_role_permissions WHERE role_slug=v_slug) THEN RAISE EXCEPTION 'revocation or legacy leak'; END IF;
 IF (SELECT count(*) FROM private.e1_admin_audit WHERE revision BETWEEN rev-3 AND rev)<>4 THEN RAISE EXCEPTION 'audit'; END IF;
 IF EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('local_crm_role_create','local_crm_role_admin_get','local_crm_role_grant_set','local_crm_role_rename') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'ACL'; END IF;
END $test$;
SELECT 'role administration assertions passed' AS result;
