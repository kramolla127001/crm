\ir ../e5/module-availability.candidate.sql
\ir analytics-overview.candidate.sql
DO $test$
DECLARE rev bigint; pr uuid; first_day date; last_day date; v jsonb; zone text; baseline bigint;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 SELECT id INTO STRICT pr FROM private.e1_processes WHERE name='Grouped predicate fixture';
 SELECT min((created_at AT TIME ZONE zone)::date),max((created_at AT TIME ZONE zone)::date)+1 INTO first_day,last_day FROM private.crm_requests WHERE process_id=pr;
 IF first_day IS NULL OR (SELECT count(*) FROM private.crm_requests WHERE process_id=pr)<>2 THEN RAISE EXCEPTION 'Missing grouped request fixtures';END IF;
 IF upper(private.crm_analytics_period('2026-03-29','2026-03-30','Europe/Amsterdam'))-lower(private.crm_analytics_period('2026-03-29','2026-03-30','Europe/Amsterdam'))<>interval '23 hours' OR upper(private.crm_analytics_period('2026-10-25','2026-10-26','Europe/Amsterdam'))-lower(private.crm_analytics_period('2026-10-25','2026-10-26','Europe/Amsterdam'))<>interval '25 hours' THEN RAISE EXCEPTION 'DST boundaries';END IF;
 IF private.crm_module_is_enabled('unknown') THEN RAISE EXCEPTION 'Unknown module enabled';END IF;
 SELECT count(*) INTO baseline FROM private.e1_admin_audit;
 SET LOCAL ROLE service_role;
 IF public.local_crm_module_availability_get('published-access-staff') IS DISTINCT FROM '{"canonical_analytics":true}'::jsonb THEN RAISE EXCEPTION 'Default availability';END IF;
 BEGIN PERFORM public.local_crm_module_admin_get('published-access-staff');RAISE EXCEPTION 'Nonowner module admin';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_module_admin_set('published-access-staff',rev,'canonical_analytics',false);RAISE EXCEPTION 'Nonowner disable';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_module_admin_set('fixture-token-3',rev,'legacy_tasks',false);RAISE EXCEPTION 'Unknown module mutation';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_module_admin_set('fixture-token-3',rev-1,'canonical_analytics',false);RAISE EXCEPTION 'Stale module mutation';EXCEPTION WHEN serialization_failure THEN NULL;END;
 v:=public.local_crm_analytics_catalog('published-access-staff');
 IF jsonb_array_length(v->'metrics')<>5 OR v->>'permission'<>'tasks.view_details' THEN RAISE EXCEPTION 'Metric catalog';END IF;
 v:=public.local_crm_analytics_overview('published-access-staff',first_day,last_day,pr);
 IF v->>'created' IS DISTINCT FROM '2' OR v->>'open_now' IS DISTINCT FROM '2' OR v->>'terminal_now' IS DISTINCT FROM '0' OR jsonb_array_length(v->'stage_distribution')<>1 OR v#>>'{stage_distribution,0,stage_name}' IS DISTINCT FROM 'Work' OR v#>>'{stage_distribution,0,count}' IS DISTINCT FROM '2' OR (SELECT sum((d->>'count')::bigint) FROM jsonb_array_elements(v->'created_by_day') d)<>2 THEN RAISE EXCEPTION 'Cohort counts';END IF;
 IF v::text LIKE '%PRIVATE_GROUP_OPERAND%' OR v::text LIKE '%Private group label%' OR v::text LIKE '%Grouped predicate request%' THEN RAISE EXCEPTION 'Raw request metadata disclosure';END IF;
 v:=public.local_crm_analytics_overview('fixture-token-3',first_day,last_day,pr);
 IF v->>'created' IS DISTINCT FROM '0' OR v->'stage_distribution'<>'[]'::jsonb THEN RAISE EXCEPTION 'Implicit owner analytics grant';END IF;
 v:=public.local_crm_analytics_overview('published-access-staff',first_day,last_day,gen_random_uuid());
 IF v->>'created' IS DISTINCT FROM '0' OR v->'stage_distribution'<>'[]'::jsonb THEN RAISE EXCEPTION 'Unknown process projection';END IF;
 BEGIN PERFORM public.local_crm_analytics_overview('published-access-staff',first_day,first_day,pr);RAISE EXCEPTION 'Empty range';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_analytics_catalog('invalid');RAISE EXCEPTION 'Invalid session';EXCEPTION WHEN invalid_authorization_specification THEN NULL;END;
 v:=public.local_crm_module_admin_set('fixture-token-3',rev,'canonical_analytics',false);rev:=rev+1;
 IF v->>'configuration_revision' IS DISTINCT FROM rev::text OR v->'canonical_analytics'<>'false'::jsonb THEN RAISE EXCEPTION 'Module disable';END IF;
 BEGIN PERFORM public.local_crm_analytics_overview('published-access-staff',first_day,last_day,pr);RAISE EXCEPTION 'Disabled query';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_analytics_catalog('fixture-token-3');RAISE EXCEPTION 'Owner bypass disabled module';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 IF public.local_crm_module_admin_set('fixture-token-3',rev,'canonical_analytics',false) IS DISTINCT FROM v THEN RAISE EXCEPTION 'No-op revision';END IF;
 v:=public.local_crm_admin_audit_list('fixture-token-3',NULL,1);
 IF v#>>'{items,0,action}' IS DISTINCT FROM 'system.module.set' THEN RAISE EXCEPTION 'Audit integration';END IF;
 PERFORM public.local_crm_module_admin_set('fixture-token-3',rev,'canonical_analytics',true);rev:=rev+1;
 IF public.local_crm_analytics_overview('published-access-staff',first_day,last_day,pr)->>'created' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'Re-enable';END IF;
 RESET ROLE;
 IF (SELECT count(*) FROM private.e1_admin_audit)<>baseline+2 OR (SELECT revision FROM private.e1_admin_state WHERE singleton)<>rev THEN RAISE EXCEPTION 'Audit/revision count';END IF;
 IF has_table_privilege('service_role','private.crm_module_availability','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('service_role','private.crm_module_is_enabled(text)','EXECUTE') OR has_function_privilege('service_role','private.crm_analytics_period(date,date,text)','EXECUTE') OR EXISTS(SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND (p.proname LIKE 'local_crm_analytics_%' OR p.proname LIKE 'local_crm_module_%') AND (has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR NOT has_function_privilege('service_role',p.oid,'EXECUTE'))) THEN RAISE EXCEPTION 'Analytics and module ACL';END IF;
END $test$;
SELECT 'E6 scoped cohort counts, calendar bounds, no implicit owner grant and module disable/re-enable assertions passed' AS result;
