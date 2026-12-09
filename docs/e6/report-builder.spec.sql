\ir report-builder.candidate.sql
DO $test$
DECLARE rev bigint; reporter text; other_role text; pr uuid; outside_pr uuid; reporting_zone text; prior_history_scopes text[]; prior_history_processes uuid[]; cfg jsonb; flow_result jsonb; group_row jsonb; bucket jsonb; flow_cfg jsonb; r jsonb; v jsonb; report_id uuid; bad jsonb; rejected integer:=0;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 SELECT timezone INTO STRICT reporting_zone FROM private.crm_system_settings WHERE singleton;
 SELECT role INTO STRICT reporter FROM public.profiles WHERE id=private.local_actor('fixture-token-6');
 SELECT role INTO STRICT other_role FROM public.profiles WHERE id=private.local_actor('published-access-staff');
 IF reporter=other_role THEN RAISE EXCEPTION 'Independent fixture roles required';END IF;
 SELECT id INTO STRICT pr FROM private.e1_processes WHERE name='Analytics version policy fixture';
 SELECT id INTO STRICT outside_pr FROM private.e1_processes WHERE name='Grouped predicate fixture';
 cfg:=jsonb_build_object('version',1,'mode','cohort','from','2026-01-05','until','2026-01-06','process_id',pr,'metrics',jsonb_build_array('created','created_by_day'));
 flow_cfg:=cfg||'{"mode":"flow","metrics":["process_sla","stage_visits"]}';
 PERFORM private.crm_validate_report_config(cfg);
 PERFORM private.crm_validate_report_config(cfg||'{"metrics":["by_process","by_department","by_team"]}');
 BEGIN PERFORM private.crm_validate_report_config(flow_cfg||'{"metrics":["by_process"]}');RAISE EXCEPTION 'Cohort breakdown accepted in flow';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 FOR bad IN SELECT x FROM jsonb_array_elements(jsonb_build_array('null'::jsonb,cfg-'metrics',cfg||'{"unknown":true}',cfg||'{"version":2}',cfg||'{"metrics":[]}',cfg||'{"metrics":["created","created"]}',cfg||'{"metrics":["process_sla"]}',cfg||'{"metrics":[null]}',cfg||'{"from":"2026-02-30"}',cfg||'{"until":"2028-01-01"}',cfg||'{"process_id":"bad-id"}',cfg||'{"mode":"invalid"}')) x LOOP
  BEGIN PERFORM private.crm_validate_report_config(bad);RAISE EXCEPTION 'Invalid config accepted';EXCEPTION WHEN invalid_parameter_value THEN rejected:=rejected+1;END;
 END LOOP;
 IF rejected<>12 THEN RAISE EXCEPTION 'Validation fixture count';END IF;
 PERFORM private.crm_validate_report_config(cfg||'{"period":"current_month"}');
 FOR bad IN SELECT x FROM jsonb_array_elements(jsonb_build_array(cfg||'{"period":null}',cfg||'{"period":7}',cfg||'{"period":"arbitrary"}')) x LOOP
  BEGIN PERFORM private.crm_validate_report_config(bad);RAISE EXCEPTION 'Invalid relative period accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 END LOOP;
 IF private.crm_report_relative_bounds('current_month','2026-03-01 00:30+00','America/New_York') IS DISTINCT FROM ARRAY[date '2026-02-01',date '2026-03-01']
 OR private.crm_report_relative_bounds('previous_month','2024-03-01 00:30+00','UTC') IS DISTINCT FROM ARRAY[date '2024-02-01',date '2024-03-01']
 OR private.crm_report_relative_bounds('last_7_days','2026-03-29 01:30+00','Europe/Amsterdam') IS DISTINCT FROM ARRAY[date '2026-03-23',date '2026-03-30']
 OR private.crm_report_relative_bounds('last_30_days','2026-01-01 00:00+00','UTC') IS DISTINCT FROM ARRAY[date '2025-12-03',date '2026-01-02'] THEN RAISE EXCEPTION 'Relative date boundaries';END IF;
 IF has_function_privilege('service_role','private.crm_report_relative_bounds(text,timestamptz,text)','EXECUTE') OR has_function_privilege('anon','private.crm_report_relative_bounds(text,timestamptz,text)','EXECUTE') THEN RAISE EXCEPTION 'Relative helper ACL';END IF;
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_reports_list('fixture-token-3');RAISE EXCEPTION 'Owner report permission bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_report_run('fixture-token-6',cfg);RAISE EXCEPTION 'Missing reporting grant bypass';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,reporter,'analytics.canonical_view',ARRAY['process'],ARRAY[pr]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,other_role,'analytics.canonical_view',ARRAY['process'],ARRAY[pr]);rev:=rev+1;
 v:=public.local_crm_report_processes('fixture-token-6',NULL);
 IF jsonb_array_length(v->'items')<>1 OR v#>>'{items,0,id}' IS DISTINCT FROM pr::text OR v->'next_after'<>'null'::jsonb THEN RAISE EXCEPTION 'Scoped process options';END IF;
 IF public.local_crm_report_processes('fixture-token-6',pr)->'items'<>'[]'::jsonb THEN RAISE EXCEPTION 'Process cursor';END IF;
 r:=public.local_crm_report_save('fixture-token-6',NULL,NULL,'  Personal fixture  ',cfg);
 report_id:=(r->>'id')::uuid;
 IF r->>'name' IS DISTINCT FROM 'Personal fixture' OR r->'config' IS DISTINCT FROM cfg OR r->>'revision' IS DISTINCT FROM '0' OR r?'owner_id' OR r?'metrics' THEN RAISE EXCEPTION 'Saved definition roundtrip';END IF;
 IF public.local_crm_report_save('fixture-token-6',report_id,0,'Personal fixture',cfg) IS DISTINCT FROM r THEN RAISE EXCEPTION 'No-op revision';END IF;
 BEGIN PERFORM public.local_crm_report_save('fixture-token-6',NULL,NULL,'PERSONAL FIXTURE',cfg);RAISE EXCEPTION 'Duplicate name';EXCEPTION WHEN unique_violation THEN NULL;END;
 IF public.local_crm_reports_list('published-access-staff')->'items'<>'[]'::jsonb THEN RAISE EXCEPTION 'Cross-owner list leak';END IF;
 BEGIN PERFORM public.local_crm_report_save('published-access-staff',report_id,0,'Hijack',cfg);RAISE EXCEPTION 'Cross-owner update';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_report_archive_set('published-access-staff',report_id,0,true);RAISE EXCEPTION 'Cross-owner archive';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_report_run('fixture-token-6',cfg);
 IF v#>>'{metrics,created}' IS DISTINCT FROM '1' OR (v->'metrics')?'open_now' OR (v->'metrics')?'stage_distribution' OR v::text LIKE '%SYNTHETIC_REPORT_PRIVATE_TITLE%' THEN RAISE EXCEPTION 'Scoped projection';END IF;
 v:=public.local_crm_report_run('fixture-token-6',cfg||'{"metrics":["by_process","by_department","by_team"]}');
 IF v#>>'{metrics,by_process,0,group_id}' IS DISTINCT FROM pr::text OR v#>>'{metrics,by_process,0,created}' IS DISTINCT FROM '1'
 OR v#>>'{metrics,by_process,0,terminal_now}' IS DISTINCT FROM '1' OR v#>>'{metrics,by_department,0,created}' IS DISTINCT FROM '1' OR v#>>'{metrics,by_team,0,created}' IS DISTINCT FROM '1'
 OR jsonb_array_length(v#>'{metrics,by_process}')<>1 OR (v->'metrics')?'created' THEN RAISE EXCEPTION 'Scoped cohort breakdown';END IF;
 v:=public.local_crm_report_run('fixture-token-6',cfg||jsonb_build_object('process_id',outside_pr,'metrics',jsonb_build_array('by_process')));
 IF v#>'{metrics,by_process}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Breakdown scope leak';END IF;
 -- Reporting-only actor cannot enumerate request identities; staff with both grants can.
 v:=public.local_crm_report_drilldown('fixture-token-6',cfg,reporting_zone,'created','{}',NULL);
 IF v->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Analytics-only identity leak';END IF;
 v:=public.local_crm_report_drilldown('published-access-staff',cfg,reporting_zone,'created','{}',NULL);
 IF jsonb_array_length(v->'items')<>1 OR (v#>'{items,0}')?'title' OR (v#>'{items,0}')?'description' THEN RAISE EXCEPTION 'Card permission intersection';END IF;
 BEGIN PERFORM public.local_crm_report_drilldown('published-access-staff',cfg,reporting_zone,'created','{"unknown":true}',NULL);RAISE EXCEPTION 'Unknown bucket accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_report_drilldown('published-access-staff',cfg,reporting_zone,'created_by_day','{"day":"2026-01-06"}',NULL);RAISE EXCEPTION 'Out-of-period day accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_report_run('fixture-token-6',flow_cfg);
 IF v#>>'{metrics,process_sla,0,breached}' IS DISTINCT FROM '1' OR (v#>'{metrics,process_sla,0}')?'lead_mean_seconds' OR jsonb_array_length(v#>'{metrics,stage_visits}')<>2 OR (v#>'{metrics,stage_visits,0}')?'sla_breached' OR (v->'metrics')?'outcomes' THEN RAISE EXCEPTION 'Selected flow/SLA projection';END IF;
 -- Flow details require history in addition to reporting and card visibility.
 v:=public.local_crm_report_drilldown('fixture-token-6',flow_cfg||'{"metrics":["transitions"]}',reporting_zone,'transitions','{}',NULL);
 IF v->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'History identity leak';END IF;
 BEGIN PERFORM public.local_crm_report_drilldown('fixture-token-6',flow_cfg||'{"metrics":["transitions"]}',reporting_zone,'transitions','{}','9223372036854775808');RAISE EXCEPTION 'Overflow cursor accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_report_drilldown('published-access-staff',cfg,reporting_zone,'created','{}','123');RAISE EXCEPTION 'Numeric cohort cursor accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 -- Grant fixture staff history explicitly for the positive case, preserving prior configuration.
 RESET ROLE;
 SELECT coalesce(array_agg(scope ORDER BY scope),ARRAY[]::text[]) INTO prior_history_scopes FROM private.e1_task_permission_scopes WHERE role_slug=other_role AND permission_key='history.view';
 SELECT coalesce(array_agg(process_id ORDER BY process_id),ARRAY[]::uuid[]) INTO prior_history_processes FROM private.e1_task_permission_processes WHERE role_slug=other_role AND permission_key='history.view';
 SET LOCAL ROLE service_role;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,other_role,'history.view',ARRAY['process'],ARRAY[pr]);rev:=rev+1;
 v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg||'{"metrics":["transitions","terminal_entries","outcomes","stage_visits"]}',reporting_zone,'transitions','{}',NULL);
 IF jsonb_array_length(v->'items')<>4 OR jsonb_typeof(v#>'{items,0,event_id}') IS DISTINCT FROM 'string' OR (SELECT count(DISTINCT x->>'event_id') FROM jsonb_array_elements(v->'items') x)<>4 OR (SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(v->'items') x)<>1 OR (v#>'{items,0}')?'title' THEN RAISE EXCEPTION 'Repeated transition detail';END IF;
 v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg||'{"metrics":["terminal_entries"]}',reporting_zone,'terminal_entries','{}',NULL);
 IF jsonb_array_length(v->'items')<>1 THEN RAISE EXCEPTION 'Terminal detail';END IF;
 v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg||'{"metrics":["outcomes"]}',reporting_zone,'outcomes','{"outcome":"success"}',NULL);
 IF jsonb_array_length(v->'items')<>1 THEN RAISE EXCEPTION 'Outcome detail';END IF;
 -- Parity against the same actor's aggregate for the fully visible four-transition fixture.
 flow_result:=public.local_crm_report_run('published-access-staff',flow_cfg||'{"metrics":["process_sla","stage_sla","duration_by_mode"]}');
 v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg,reporting_zone,'process_sla','{"time_mode":"working","count":"breached"}',NULL);
 IF jsonb_array_length(v->'items')::text IS DISTINCT FROM flow_result#>>'{metrics,process_sla,0,breached}'
 OR (v#>>'{items,0,actual_seconds}')::numeric IS DISTINCT FROM 25200::numeric OR (v#>>'{items,0,target_seconds}')::numeric IS DISTINCT FROM 21600::numeric
 OR (v#>>'{items,0,overrun_seconds}')::numeric IS DISTINCT FROM 3600::numeric OR v#>'{items,0,sla_breached}' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Process SLA detail parity';END IF;
 v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg,reporting_zone,'process_sla','{"time_mode":"working","count":"measured"}',NULL);
 IF jsonb_array_length(v->'items')::text IS DISTINCT FROM flow_result#>>'{metrics,process_sla,0,measured}' THEN RAISE EXCEPTION 'Process measured parity';END IF;
 FOR group_row IN SELECT x FROM jsonb_array_elements(flow_result#>'{metrics,stage_sla}') x LOOP
  bucket:=jsonb_build_object('process_id',group_row->'process_id','version_id',group_row->'version_id','stage_id',group_row->'stage_id','time_mode',group_row->'time_mode');
  v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg||'{"metrics":["stage_sla"]}',reporting_zone,'stage_sla',bucket||'{"count":"measured"}',NULL);
  IF jsonb_array_length(v->'items')::text IS DISTINCT FROM group_row->>'measured' THEN RAISE EXCEPTION 'Stage measured parity';END IF;
  v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg||'{"metrics":["stage_sla"]}',reporting_zone,'stage_sla',bucket||'{"count":"breached"}',NULL);
  IF jsonb_array_length(v->'items')::text IS DISTINCT FROM group_row->>'breached' OR EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'sla_breached'<>'true' OR (x->>'actual_seconds')::numeric<=(x->>'target_seconds')::numeric) THEN RAISE EXCEPTION 'Stage breach parity';END IF;
 END LOOP;
 v:=public.local_crm_report_drilldown('published-access-staff',flow_cfg||'{"metrics":["duration_by_mode"]}',reporting_zone,'duration_by_mode','{"time_mode":"working","count":"cycle_measured"}',NULL);
 IF jsonb_array_length(v->'items')::text IS DISTINCT FROM flow_result#>>'{metrics,duration_by_mode,0,cycle_measured}' OR (v#>>'{items,0,actual_seconds}')::numeric IS DISTINCT FROM 18000::numeric THEN RAISE EXCEPTION 'Cycle detail parity';END IF;
 BEGIN PERFORM public.local_crm_report_drilldown('published-access-staff',flow_cfg,reporting_zone,'process_sla','{"time_mode":"working","count":"breached","target_seconds":0}',NULL);RAISE EXCEPTION 'SLA target override accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,other_role,'history.view',prior_history_scopes,prior_history_processes);rev:=rev+1;
 r:=public.local_crm_report_save('fixture-token-6',report_id,0,'Renamed fixture',flow_cfg);
 IF r->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Revision increment';END IF;
 BEGIN PERFORM public.local_crm_report_save('fixture-token-6',report_id,0,'Stale',cfg);RAISE EXCEPTION 'Stale write';EXCEPTION WHEN serialization_failure THEN NULL;END;
 r:=public.local_crm_report_archive_set('fixture-token-6',report_id,1,true);
 IF r->>'revision' IS DISTINCT FROM '2' OR r->'archived' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Archive';END IF;
 BEGIN PERFORM public.local_crm_report_save('fixture-token-6',report_id,2,'Archived write',cfg);RAISE EXCEPTION 'Archived write';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.local_crm_report_archive_set('fixture-token-6',report_id,2,false);
 IF r->>'revision' IS DISTINCT FROM '3' OR r->'archived' IS DISTINCT FROM 'false'::jsonb THEN RAISE EXCEPTION 'Restore';END IF;
 PERFORM public.local_crm_module_admin_set('fixture-token-3',rev,'canonical_analytics',false);rev:=rev+1;
 BEGIN PERFORM public.local_crm_reports_list('fixture-token-6');RAISE EXCEPTION 'Disabled list';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_report_run('fixture-token-6',cfg);RAISE EXCEPTION 'Disabled run';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.local_crm_module_admin_set('fixture-token-3',rev,'canonical_analytics',true);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,reporter,'analytics.canonical_view',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,other_role,'analytics.canonical_view',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 BEGIN PERFORM public.local_crm_report_run('fixture-token-6',cfg);RAISE EXCEPTION 'Saved report retained revoked access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_reports_list('fixture-token-6');RAISE EXCEPTION 'Revoked list';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 RESET ROLE;
 IF has_function_privilege('service_role','private.crm_report_cohort_breakdowns(uuid,date,date,uuid,jsonb)','EXECUTE') OR has_function_privilege('authenticated','private.crm_report_cohort_breakdowns(uuid,date,date,uuid,jsonb)','EXECUTE') OR has_function_privilege('anon','private.crm_report_cohort_breakdowns(uuid,date,date,uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Breakdown helper ACL';END IF;
 IF has_function_privilege('service_role','private.crm_report_flow_drilldown(text,uuid,tstzrange,uuid,text,jsonb,bigint)','EXECUTE') OR has_function_privilege('authenticated','private.crm_report_flow_drilldown(text,uuid,tstzrange,uuid,text,jsonb,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Flow detail helper ACL';END IF;
 IF has_function_privilege('authenticated','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('anon','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') THEN RAISE EXCEPTION 'Drilldown ACL';END IF;
 IF has_table_privilege('service_role','private.crm_analytics_reports','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('service_role','private.crm_report_project(jsonb,jsonb)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_report_run(text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Report ACL';END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_analytics_reports WHERE id=report_id AND config=flow_cfg AND NOT archived AND revision=3) THEN RAISE EXCEPTION 'Revocation destroyed report definition';END IF;
END $test$;
SELECT 'E6 report definitions, scope isolation, selected metric projection, revision, archive, module and revocation assertions passed' AS result;
