-- Run only AFTER the pinned E3-E6 candidate SQL, inside the SAME rollback-only
-- transaction on Preview or a dedicated equivalent database. Never production.
-- Real sessions, roles, scopes and RPCs. Direct inserts build disposable fixtures;
-- no existing account or grant is modified, and baseline identity sequences are
-- not advanced. This is not a request mutation/admin RPC test.
DO $guard$
BEGIN
 IF to_regclass('private.crm_analytics_library') IS NULL OR to_regclass('private.crm_analytics_reports') IS NULL
 OR EXISTS(SELECT 1 FROM private.crm_requests) OR EXISTS(SELECT 1 FROM private.crm_request_events)
 OR EXISTS(SELECT 1 FROM private.crm_analytics_library) OR EXISTS(SELECT 1 FROM private.crm_analytics_reports) THEN
  RAISE EXCEPTION 'Refusing fixture outside empty rehearsed analytics schema';
 END IF;
END $guard$;
DO $test$
DECLARE
 suffix text:=substr(replace(gen_random_uuid()::text,'-',''),1,16);
 rp text:='e6p_'||suffix; rr text:='e6r_'||suffix; ro text:='e6o_'||suffix;
 pub uuid:=gen_random_uuid(); reader uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
 tp text:=gen_random_uuid()::text||gen_random_uuid()::text; tr text:=gen_random_uuid()::text||gen_random_uuid()::text; tx text:=gen_random_uuid()::text||gen_random_uuid()::text;
 pr uuid:=gen_random_uuid(); other_pr uuid:=gen_random_uuid(); ver uuid:=gen_random_uuid(); other_ver uuid:=gen_random_uuid();
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); z uuid:=gen_random_uuid(); oa uuid:=gen_random_uuid(); oz uuid:=gen_random_uuid();
 q uuid:=gen_random_uuid(); oq uuid:=gen_random_uuid();
 zone text; cfg jsonb; flow_cfg jsonb; audience jsonb; dash jsonb; r jsonb; v jsonb; rid uuid; did uuid; personal_id uuid;
BEGIN
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 INSERT INTO public.app_roles(slug,name) VALUES(rp,'E6 rehearsal publisher '||suffix),(rr,'E6 rehearsal reader '||suffix),(ro,'E6 rehearsal outsider '||suffix);
 INSERT INTO public.app_users(id,login,password_hash,full_name) VALUES
 (pub,rp,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'),'Synthetic publisher'),
 (reader,rr,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'),'Synthetic reader'),
 (outsider,ro,encode(extensions.digest(gen_random_uuid()::text,'sha256'),'hex'),'Synthetic outsider');
 UPDATE public.profiles SET role=CASE id WHEN pub THEN rp WHEN reader THEN rr ELSE ro END WHERE id IN (pub,reader,outsider);
 INSERT INTO private.app_sessions(token_digest,user_id,expires_at) VALUES
 (encode(extensions.digest(tp,'sha256'),'hex'),pub,now()+interval '10 minutes'),
 (encode(extensions.digest(tr,'sha256'),'hex'),reader,now()+interval '10 minutes'),
 (encode(extensions.digest(tx,'sha256'),'hex'),outsider,now()+interval '10 minutes');
 IF private.local_actor(tp) IS DISTINCT FROM pub OR private.local_actor(tr) IS DISTINCT FROM reader OR private.local_actor(tx) IS DISTINCT FROM outsider THEN RAISE EXCEPTION 'Real session setup';END IF;
 INSERT INTO private.e1_processes(id,name) VALUES(pr,'E6 rehearsal process '||suffix),(other_pr,'E6 isolated process '||suffix);
 INSERT INTO private.crm_process_versions(id,process_id,version_no,analytics_policy) VALUES
 (ver,pr,1,jsonb_build_object('time_mode','calendar','cycle_start_stage_id',b,'outcomes',jsonb_build_object(z::text,'success'),'process_sla_minutes',360,'stage_sla_minutes',jsonb_build_object(a::text,120,b::text,90))),
 (other_ver,other_pr,1,'{"time_mode":"calendar"}');
 INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal) VALUES
 (a,ver,'Start',0,true,false),(b,ver,'Work',1,false,false),(z,ver,'Done',2,false,true),(oa,other_ver,'Start',0,true,false),(oz,other_ver,'Done',1,false,true);
 INSERT INTO private.crm_process_transitions(version_id,from_stage_id,to_stage_id) VALUES(ver,a,b),(ver,b,a),(ver,b,z),(other_ver,oa,oz);
 INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
 SELECT version_id,from_stage_id,to_stage_id,rr FROM private.crm_process_transitions WHERE version_id IN(ver,other_ver);
 UPDATE private.crm_process_versions SET published_at=clock_timestamp() WHERE id IN(ver,other_ver);
 INSERT INTO private.crm_requests(id,number,title,created_by,process_id,version_id,stage_id,revision,created_at,updated_at) OVERRIDING SYSTEM VALUE VALUES
 (q,9007199254740993,'E6_REHEARSAL_PRIVATE_TITLE',reader,pr,ver,z,4,'2026-01-05 08:00+00','2026-01-05 16:00+00'),
 (oq,9007199254740994,'E6_REHEARSAL_OUTSIDE_TITLE',outsider,other_pr,other_ver,oz,1,'2026-01-05 08:00+00','2026-01-05 10:00+00');
 INSERT INTO private.crm_request_events(id,request_id,actor_id,revision,action,changed_fields,created_at) OVERRIDING SYSTEM VALUE
 SELECT 9007199254741000::bigint+x.rev,q,reader,x.rev,CASE WHEN x.rev=0 THEN 'request.created' ELSE 'request.transitioned' END,
 CASE WHEN x.rev=0 THEN '{}'::jsonb ELSE jsonb_build_object('from_stage_id',x.f,'to_stage_id',x.t) END,
 '2026-01-05 08:00+00'::timestamptz+x.rev*interval '2 hours'
 FROM (VALUES(0,NULL::uuid,NULL::uuid),(1,a,b),(2,b,a),(3,a,b),(4,b,z)) x(rev,f,t);
 INSERT INTO private.crm_request_events(id,request_id,actor_id,revision,action,changed_fields,created_at) OVERRIDING SYSTEM VALUE VALUES
 (9007199254741010,oq,outsider,0,'request.created','{}','2026-01-05 08:00+00'),
 (9007199254741011,oq,outsider,1,'request.transitioned',jsonb_build_object('from_stage_id',oa,'to_stage_id',oz),'2026-01-05 10:00+00');
 cfg:=jsonb_build_object('version',1,'mode','cohort','from','2026-01-05','until','2026-01-06','process_id',pr,'metrics',jsonb_build_array('created','by_process'));
 flow_cfg:=cfg||'{"mode":"flow","metrics":["transitions","process_sla","stage_sla"]}';
 audience:=jsonb_build_object('mode','selected','roles',jsonb_build_array(rr),'teams','[]'::jsonb,'departments','[]'::jsonb);
 dash:=jsonb_build_object('version',1,'tiles',jsonb_build_array(jsonb_build_object('id','tile1','title','Fixture','width','half','config',flow_cfg)));
 -- All calls below are made as the real Gateway database role.
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_report_run(tr,cfg);RAISE EXCEPTION 'Missing reporting grant allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_report_run('invalid-rehearsal-token',cfg);RAISE EXCEPTION 'Invalid session allowed';EXCEPTION WHEN invalid_authorization_specification THEN NULL;END;
 RESET ROLE;
 INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(rp,'analytics.canonical_view'),(rr,'analytics.canonical_view'),(ro,'analytics.canonical_view');
 INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope) VALUES(rp,'analytics.canonical_view','process'),(rr,'analytics.canonical_view','process'),(ro,'analytics.canonical_view','process');
 INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,scope,process_id) VALUES(rp,'analytics.canonical_view','process',pr),(rr,'analytics.canonical_view','process',other_pr),(ro,'analytics.canonical_view','process',pr);
 SET LOCAL ROLE service_role;
 v:=public.local_crm_report_run(tp,cfg);
 IF v#>>'{metrics,created}' IS DISTINCT FROM '1' OR v#>>'{metrics,by_process,0,created}' IS DISTINCT FROM '1' OR v::text LIKE '%E6_REHEARSAL_PRIVATE_TITLE%' THEN RAISE EXCEPTION 'Publisher aggregate projection';END IF;
 v:=public.local_crm_report_run(tr,cfg);
 IF v#>>'{metrics,created}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Process scope leaked';END IF;
 v:=public.local_crm_report_drilldown(tp,cfg,zone,'created','{}',NULL);
 IF v->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Analytics-only identity leak';END IF;
 BEGIN PERFORM public.local_crm_request_detail(tp,q);RAISE EXCEPTION 'Analytics-only card access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 r:=public.local_crm_report_save(tp,NULL,NULL,'Rehearsal personal',cfg);personal_id:=(r->>'id')::uuid;
 IF public.local_crm_reports_list(tr)->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Personal ownership leak';END IF;
 BEGIN PERFORM public.local_crm_report_save(tr,personal_id,0,'Hijack',cfg);RAISE EXCEPTION 'Personal report takeover';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_analytics_library_save(tp,NULL,NULL,'report','Denied',cfg,audience);RAISE EXCEPTION 'Publication without grant';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 RESET ROLE;
 INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(rp,'analytics.publish_reports'),(rr,'tasks.view_details');
 INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope) VALUES(rp,'analytics.publish_reports','all'),(rr,'tasks.view_details','process');
 INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,scope,process_id) VALUES(rr,'tasks.view_details','process',pr);
 SET LOCAL ROLE service_role;
 r:=public.local_crm_analytics_library_save(tp,NULL,NULL,'report','Rehearsal shared',cfg,audience);rid:=(r->>'id')::uuid;
 IF public.local_crm_analytics_library_list(tx,NULL)->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Non-audience list leak';END IF;
 BEGIN PERFORM public.local_crm_analytics_library_run(tx,rid,0,NULL);RAISE EXCEPTION 'Non-audience run';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_analytics_library_run(tr,rid,0,NULL);
 IF v#>>'{result,metrics,created}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Publisher scope transferred';END IF;
 v:=public.local_crm_analytics_library_drilldown(tr,rid,0,NULL,NULL,'2026-01-05','2026-01-06',zone,'created','{}',NULL);
 IF v->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Card-only scope leaked detail';END IF;
 BEGIN PERFORM public.local_crm_analytics_library_save(tp,NULL,NULL,'dashboard','Denied',dash,audience);RAISE EXCEPTION 'Report grant permits dashboard publication';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 RESET ROLE;
 -- Change only fixture reader's scope to the target process.
 UPDATE private.e1_task_permission_processes SET process_id=pr WHERE role_slug=rr AND permission_key='analytics.canonical_view';
 SET LOCAL ROLE service_role;
 v:=public.local_crm_analytics_library_drilldown(tr,rid,0,NULL,NULL,'2026-01-05','2026-01-06',zone,'created','{}',NULL);
 IF jsonb_array_length(v->'items')<>1 OR v#>>'{items,0,id}' IS DISTINCT FROM q::text OR v#>>'{items,0,number}' IS DISTINCT FROM '9007199254740993' OR (v#>'{items,0}')?'title' THEN RAISE EXCEPTION 'Dual permission detail';END IF;
 PERFORM public.local_crm_request_detail(tr,q);
 v:=public.local_crm_report_drilldown(tr,flow_cfg,zone,'transitions','{}',NULL);
 IF v->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'History permission bypass';END IF;
 RESET ROLE;
 INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(rr,'history.view'),(rp,'analytics.publish_dashboards');
 INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope) VALUES(rr,'history.view','process'),(rp,'analytics.publish_dashboards','all');
 INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,scope,process_id) VALUES(rr,'history.view','process',pr);
 SET LOCAL ROLE service_role;
 v:=public.local_crm_report_drilldown(tr,flow_cfg,zone,'transitions','{}',NULL);
 IF jsonb_array_length(v->'items')<>4 OR (SELECT count(DISTINCT x->>'event_id') FROM jsonb_array_elements(v->'items') x)<>4 OR (SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(v->'items') x)<>1 THEN RAISE EXCEPTION 'Three-way history permission or event identity';END IF;
 r:=public.local_crm_analytics_library_save(tp,NULL,NULL,'dashboard','Rehearsal dashboard',dash,audience);did:=(r->>'id')::uuid;
 v:=public.local_crm_analytics_library_drilldown(tr,did,0,'tile1',NULL,'2026-01-05','2026-01-06',zone,'process_sla','{"time_mode":"calendar","count":"breached"}',NULL);
 IF jsonb_array_length(v->'items')<>1 OR (v#>>'{items,0,actual_seconds}')::numeric IS DISTINCT FROM 28800::numeric OR (v#>>'{items,0,target_seconds}')::numeric IS DISTINCT FROM 21600::numeric OR (v#>>'{items,0,overrun_seconds}')::numeric IS DISTINCT FROM 7200::numeric THEN RAISE EXCEPTION 'Shared SLA detail';END IF;
 BEGIN PERFORM public.local_crm_analytics_library_drilldown(tr,did,1,'tile1',NULL,'2026-01-05','2026-01-06',zone,'transitions','{}',NULL);RAISE EXCEPTION 'Stale revision';EXCEPTION WHEN serialization_failure THEN NULL;END;
 BEGIN PERFORM public.local_crm_analytics_library_drilldown(tr,did,0,'tile1',NULL,'2026-01-04','2026-01-06',zone,'transitions','{}',NULL);RAISE EXCEPTION 'Date override';EXCEPTION WHEN serialization_failure THEN NULL;END;
 BEGIN PERFORM public.local_crm_analytics_library_drilldown(tr,did,0,'tile1',jsonb_build_object('process_id',other_pr),'2026-01-05','2026-01-06',zone,'transitions','{}',NULL);RAISE EXCEPTION 'Process override';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 RESET ROLE;
 DELETE FROM private.e1_role_permissions WHERE role_slug=rp AND permission_key='analytics.publish_dashboards';
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_analytics_library_drilldown(tr,did,0,'tile1',NULL,'2026-01-05','2026-01-06',zone,'transitions','{}',NULL);RAISE EXCEPTION 'Revoked publication';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 RESET ROLE;
 DELETE FROM private.e1_role_permissions WHERE role_slug=rr AND permission_key='history.view';
 SET LOCAL ROLE service_role;
 IF public.local_crm_report_drilldown(tr,flow_cfg,zone,'transitions','{}',NULL)->'items' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'History revocation ineffective';END IF;
 RESET ROLE;
 UPDATE private.app_sessions SET revoked_at=clock_timestamp() WHERE user_id=reader;
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_analytics_library_run(tr,rid,0,NULL);RAISE EXCEPTION 'Revoked session accepted';EXCEPTION WHEN invalid_authorization_specification THEN NULL;END;
 RESET ROLE;
 IF has_table_privilege('service_role','private.crm_analytics_reports','SELECT') OR has_table_privilege('authenticated','private.crm_analytics_library','SELECT')
 OR has_function_privilege('anon','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') THEN RAISE EXCEPTION 'Direct access ACL';END IF;
END $test$;
