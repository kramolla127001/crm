\ir analytics-flow.candidate.sql
\ir independent-analytics.candidate.sql
\ir analytics-policy.candidate.sql
\ir analytics-policy-flow.candidate.sql
DO $test$
DECLARE rev bigint; staff uuid; role_id text; reporter_role text; pr uuid; ver uuid; q uuid;
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); z uuid:=gen_random_uuid(); outside_process uuid;
 policy jsonb; graph jsonb; v jsonb; st jsonb; d jsonb; calendar jsonb;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 staff:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=staff;
 SELECT role INTO STRICT reporter_role FROM public.profiles WHERE id=private.local_actor('fixture-token-6');
 IF reporter_role IS NULL OR reporter_role IN ('superuser','pending') OR reporter_role=role_id THEN RAISE EXCEPTION 'Reporting fixture missing';END IF;
 SELECT id INTO STRICT outside_process FROM private.e1_processes WHERE name='Grouped predicate fixture';
 calendar:='{"time_mode":"working","calendar":{"timezone":"Europe/Amsterdam","week":{"1":[[540,720],[780,1080]],"2":[[540,1080]]},"exceptions":{"2026-01-06":[]}}}';
 IF private.crm_policy_seconds(calendar,'2026-01-05 07:00+00','2026-01-05 18:00+00') IS DISTINCT FROM 28800::numeric OR private.crm_policy_seconds(calendar,'2026-01-06 07:00+00','2026-01-06 18:00+00') IS DISTINCT FROM 0::numeric THEN RAISE EXCEPTION 'Working time / holiday';END IF;
 IF private.crm_policy_seconds('{"time_mode":"working","calendar":{"timezone":"Europe/Amsterdam","week":{"7":[[0,1440]]},"exceptions":{}}}','2026-03-28 23:00+00','2026-03-29 22:00+00') IS DISTINCT FROM 82800::numeric OR private.crm_policy_seconds('{"time_mode":"working","calendar":{"timezone":"Europe/Amsterdam","week":{"7":[[0,1440]]},"exceptions":{}}}','2026-10-24 22:00+00','2026-10-25 23:00+00') IS DISTINCT FROM 90000::numeric THEN RAISE EXCEPTION 'DST work intervals';END IF;
 policy:=calendar||jsonb_build_object('cycle_start_stage_id',b,'outcomes',jsonb_build_object(z::text,'success'),'process_sla_minutes',360,'stage_sla_minutes',jsonb_build_object(a::text,120,b::text,90));
 graph:=jsonb_build_object('stages',jsonb_build_array(
  jsonb_build_object('id',a,'name','Start','is_initial',true,'is_terminal',false),
  jsonb_build_object('id',b,'name','Work','is_initial',false,'is_terminal',false),
  jsonb_build_object('id',z,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',(SELECT jsonb_agg(jsonb_build_object('from_stage_id',f,'to_stage_id',t,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id))) FROM (VALUES(a,b),(b,a),(b,z)) e(f,t)),
 'fields','[]'::jsonb,'analytics_policy',policy);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid analytics fixture',jsonb_set(graph,'{analytics_policy,calendar,week,1}','[[540,720],[700,800]]'));RAISE EXCEPTION 'Overlap accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid analytics fixture',jsonb_set(graph,'{analytics_policy,outcomes}',jsonb_build_object(a::text,'success')));RAISE EXCEPTION 'Nonterminal classification accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Analytics version policy fixture',graph);rev:=rev+1;
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;
 IF v->'analytics_policy' IS DISTINCT FROM policy THEN RAISE EXCEPTION 'Policy roundtrip';END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,graph-'analytics_policy');rev:=rev+1;
 IF v->'analytics_policy' IS DISTINCT FROM policy THEN RAISE EXCEPTION 'Omitted policy lost';END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 BEGIN UPDATE private.crm_process_versions SET analytics_policy='{}' WHERE id=ver;RAISE EXCEPTION 'Published policy changed';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 -- Use the existing synthetic business actor for canonical creation and movement.
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'SYNTHETIC_REPORT_PRIVATE_TITLE','',ARRAY[]::uuid[],NULL,ver,'{}')->>'id')::uuid;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,0,b,false);
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,1,a,false);
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,2,b,false);
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,3,z,false);
 RESET ROLE;
 -- Deterministic clock ONLY on the just-created disposable SQL fixture.
 UPDATE private.crm_requests SET created_at='2026-01-05 08:00+00',updated_at='2026-01-05 16:00+00' WHERE id=q;
 UPDATE private.crm_request_events SET created_at='2026-01-05 08:00+00'::timestamptz+revision*interval '2 hours' WHERE request_id=q;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_analytics_overview('published-access-staff','2026-01-05','2026-01-06',pr);
 IF v->>'created' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Card permission leaked report';END IF;
 v:=public.local_crm_analytics_flow('fixture-token-3','2026-01-05','2026-01-06',pr);
 IF v->>'transitions' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Implicit owner report';END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,reporter_role,'analytics.canonical_view',ARRAY['process'],ARRAY[pr]);rev:=rev+1;
 v:=public.local_crm_analytics_catalog('fixture-token-6');
 IF v->>'permission' IS DISTINCT FROM 'analytics.canonical_view' OR v->>'version' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'Independent catalog';END IF;
 v:=public.local_crm_analytics_overview('fixture-token-6','2026-01-05','2026-01-06',pr);
 IF v->>'created' IS DISTINCT FROM '1' OR v->>'terminal_now' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Independent report grant';END IF;
 BEGIN PERFORM public.local_crm_request_detail('fixture-token-6',q);RAISE EXCEPTION 'Reporting grant leaked card';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_analytics_flow('fixture-token-6','2026-01-05','2026-01-06',pr);
 IF v->>'transitions' IS DISTINCT FROM '4' OR v->>'terminal_entries' IS DISTINCT FROM '1' OR v#>>'{outcomes,success}' IS DISTINCT FROM '1' OR v#>>'{outcomes,unclassified}' IS DISTINCT FROM '0' OR v->>'excluded_incomplete_requests' IS DISTINCT FROM '0' OR v::text LIKE '%SYNTHETIC_REPORT_PRIVATE_TITLE%' OR v::text LIKE '%'||q::text||'%' THEN RAISE EXCEPTION 'Historical outcomes or raw row leak';END IF;
 d:=v#>'{duration_by_mode,0}';
 IF d->>'time_mode' IS DISTINCT FROM 'working' OR (d->>'lead_mean_seconds')::numeric IS DISTINCT FROM 25200::numeric OR (d->>'cycle_mean_seconds')::numeric IS DISTINCT FROM 18000::numeric OR d->>'process_sla_measured' IS DISTINCT FROM '1' OR d->>'process_sla_breached' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Lead/cycle/SLA';END IF;
 SELECT x INTO st FROM jsonb_array_elements(v->'stage_visits') x WHERE x->>'stage_id'=a::text;
 IF st->>'visits' IS DISTINCT FROM '2' OR (st->>'total_seconds')::numeric IS DISTINCT FROM 14400::numeric OR st->>'sla_breached' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Repeated initial stage and SLA equality';END IF;
 SELECT x INTO st FROM jsonb_array_elements(v->'stage_visits') x WHERE x->>'stage_id'=b::text;
 IF st->>'visits' IS DISTINCT FROM '2' OR (st->>'total_seconds')::numeric IS DISTINCT FROM 10800::numeric OR st->>'sla_breached' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Repeated work stage and SLA';END IF;
 IF public.local_crm_analytics_overview('fixture-token-6','2026-01-05','2026-01-06',outside_process)->>'created' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Process scope leak';END IF;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,reporter_role,'analytics.canonical_view',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 IF public.local_crm_analytics_flow('fixture-token-6','2026-01-05','2026-01-06',pr)->>'transitions' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Revocation ineffective';END IF;
 RESET ROLE;
 IF private.crm_flow_event_budget_exceeded(ARRAY[q]) OR private.crm_flow_event_budget_exceeded(ARRAY[]::uuid[]) THEN RAISE EXCEPTION 'Small history rejected by budget';END IF;
 IF has_function_privilege('service_role','private.crm_flow_event_budget_exceeded(uuid[])','EXECUTE') OR has_function_privilege('authenticated','private.crm_flow_event_budget_exceeded(uuid[])','EXECUTE') OR has_function_privilege('anon','private.crm_flow_event_budget_exceeded(uuid[])','EXECUTE') THEN RAISE EXCEPTION 'Flow budget ACL';END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_indexes WHERE schemaname='private' AND indexname='crm_requests_process_creation_idx') OR NOT EXISTS(SELECT 1 FROM pg_indexes WHERE schemaname='private' AND indexname='crm_events_flow_request_period_idx') THEN RAISE EXCEPTION 'Missing analytics indexes';END IF;
 IF has_function_privilege('service_role','private.crm_policy_seconds(jsonb,timestamptz,timestamptz)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_analytics_flow(text,date,date,uuid)','EXECUTE') THEN RAISE EXCEPTION 'Analytics ACL';END IF;
END $test$;
SELECT 'E6 independent reporting scopes, policy immutability, repeated visits, working time, outcomes and SLA passed' AS result;
