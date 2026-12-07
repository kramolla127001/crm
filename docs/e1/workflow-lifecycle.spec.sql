-- Isolated lifecycle tests; prior E1 fixtures have run.
\ir workflow-lifecycle.candidate.sql
-- New draft with cycle and exit; older published fixtures stay immutable.
INSERT INTO private.crm_process_versions(id,process_id,version_no) VALUES
 ('51000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001',3),
 ('51000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000001',4);
INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal) VALUES
 ('61000000-0000-4000-8000-000000000001','51000000-0000-4000-8000-000000000001','New',0,true,false),
 ('61000000-0000-4000-8000-000000000002','51000000-0000-4000-8000-000000000001','Review',1,false,false),
 ('61000000-0000-4000-8000-000000000003','51000000-0000-4000-8000-000000000001','Done',2,false,true),
 ('61000000-0000-4000-8000-000000000004','51000000-0000-4000-8000-000000000002','Start',0,true,false),
 ('61000000-0000-4000-8000-000000000005','51000000-0000-4000-8000-000000000002','End',1,false,true),
 ('61000000-0000-4000-8000-000000000006','51000000-0000-4000-8000-000000000002','Unreachable',2,false,false);
INSERT INTO private.crm_process_transitions VALUES
 ('51000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000002'),
 ('51000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000001'),
 ('51000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000003'),
 ('51000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000004','61000000-0000-4000-8000-000000000005');
CREATE TEMP TABLE lifecycle_results(name text PRIMARY KEY,actual boolean,expected boolean NOT NULL);
INSERT INTO lifecycle_results VALUES
 ('cycle with exit valid',private.crm_validate_process_graph('51000000-0000-4000-8000-000000000001'),true),
 ('unreachable stage invalid',private.crm_validate_process_graph('51000000-0000-4000-8000-000000000002'),false),
 ('unknown graph invalid',private.crm_validate_process_graph('51000000-0000-4000-8000-000000000099'),false);
DO $test$
BEGIN
 BEGIN
  UPDATE private.crm_process_versions SET published_at=now() WHERE id='51000000-0000-4000-8000-000000000002';
  RAISE EXCEPTION 'invalid graph published'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  INSERT INTO private.crm_process_transitions VALUES('51000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000005');
  RAISE EXCEPTION 'cross-version edge'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
END $test$;
-- Use current revision after previous suites; avoid coupling to prior counts.
SELECT public.local_crm_publish_process('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'51000000-0000-4000-8000-000000000001');
SELECT private.e1_admin_set_task_grant('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'custom_a','tasks.create',ARRAY['created'],ARRAY[]::uuid[]);
SELECT private.e1_admin_set_task_grant('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'custom_a','requests.transition',ARRAY['created'],ARRAY[]::uuid[]);
INSERT INTO lifecycle_results VALUES
 ('published version recorded',(SELECT published_at IS NOT NULL FROM private.crm_process_versions WHERE id='51000000-0000-4000-8000-000000000001'),true),
 ('publication audited',EXISTS(SELECT 1 FROM private.e1_admin_audit WHERE action='process.publish' AND subject='51000000-0000-4000-8000-000000000001'),true),
 ('creation with no context allowed',private.crm_may_create_request('fixture-token-1','40000000-0000-4000-8000-000000000001',null,null),true),
 ('created scope cannot select arbitrary context',private.crm_may_create_request('fixture-token-1','40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002',null),false),
 ('missing grant denies creation',private.crm_may_create_request('fixture-token-2','40000000-0000-4000-8000-000000000001',null,null),false),
 ('legacy owner no implicit creation',private.crm_may_create_request('fixture-token-3','40000000-0000-4000-8000-000000000001',null,null),false),
 ('transition RPC service only',has_function_privilege('service_role','public.local_crm_request_transition(text,uuid,bigint,uuid)','EXECUTE') AND NOT has_function_privilege('authenticated','public.local_crm_request_transition(text,uuid,bigint,uuid)','EXECUTE') AND NOT has_function_privilege('anon','public.local_crm_request_transition(text,uuid,bigint,uuid)','EXECUTE'),true),
 ('creation RPC service only',has_function_privilege('service_role','public.local_crm_request_create(text,uuid,uuid,uuid,text,text)','EXECUTE') AND NOT has_function_privilege('authenticated','public.local_crm_request_create(text,uuid,uuid,uuid,text,text)','EXECUTE') AND NOT has_function_privilege('anon','public.local_crm_request_create(text,uuid,uuid,uuid,text,text)','EXECUTE'),true);
DO $test$
BEGIN
 BEGIN
  DELETE FROM private.crm_process_transitions WHERE version_id='51000000-0000-4000-8000-000000000001';
  RAISE EXCEPTION 'published edges deleted'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM private.e1_admin_set_task_grant('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'custom_a','tasks.create',ARRAY['assigned'],ARRAY[]::uuid[]);
  RAISE EXCEPTION 'assigned creation grant accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_publish_process('fixture-token-1',(SELECT revision FROM private.e1_admin_state WHERE singleton),'51000000-0000-4000-8000-000000000002');
  RAISE EXCEPTION 'nonowner publication'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
SET ROLE service_role;
DO $test$
DECLARE v jsonb; q uuid;
BEGIN
 v:=public.local_crm_request_create('fixture-token-1','40000000-0000-4000-8000-000000000001',null,null,'Lifecycle request','fixture');
 q:=(v->>'id')::uuid;
 IF q IS NULL OR v->>'stage_id' IS DISTINCT FROM '61000000-0000-4000-8000-000000000001' OR v->>'revision' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'creation result'; END IF;
 BEGIN
  PERFORM public.local_crm_request_transition('fixture-token-1',q,0,'61000000-0000-4000-8000-000000000003');
  RAISE EXCEPTION 'skipped stage'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_transition('fixture-token-2',q,0,'61000000-0000-4000-8000-000000000002');
  RAISE EXCEPTION 'unauthorized transition'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 v:=public.local_crm_request_transition('fixture-token-1',q,0,'61000000-0000-4000-8000-000000000002');
 IF v->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'first transition result'; END IF;
 BEGIN
  PERFORM public.local_crm_request_transition('fixture-token-1',q,0,'61000000-0000-4000-8000-000000000003');
  RAISE EXCEPTION 'stale transition'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 v:=public.local_crm_request_transition('fixture-token-1',q,1,'61000000-0000-4000-8000-000000000001');
 IF v->>'revision' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'cycle transition result'; END IF;
 PERFORM public.local_crm_request_transition('fixture-token-1',q,2,'61000000-0000-4000-8000-000000000002');
 v:=public.local_crm_request_transition('fixture-token-1',q,3,'61000000-0000-4000-8000-000000000003');
 IF v->>'revision' IS DISTINCT FROM '4' THEN RAISE EXCEPTION 'terminal transition result'; END IF;
 BEGIN
  PERFORM public.local_crm_request_transition('fixture-token-1',q,4,'61000000-0000-4000-8000-000000000002');
  RAISE EXCEPTION 'terminal exit'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_create('fixture-token-2','40000000-0000-4000-8000-000000000001',null,null,'Denied','');
  RAISE EXCEPTION 'unauthorized create'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_create('fixture-token-1','40000000-0000-4000-8000-000000000001',null,null,' ','');
  RAISE EXCEPTION 'blank title'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_create('fixture-token-7','40000000-0000-4000-8000-000000000001',null,null,'Revoked','');
  RAISE EXCEPTION 'revoked create'; EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
END $test$;
RESET ROLE;
INSERT INTO lifecycle_results VALUES
 ('only one request created',(SELECT count(*)=1 FROM private.crm_requests WHERE title='Lifecycle request'),true),
 ('latest published version pinned',(SELECT version_id='51000000-0000-4000-8000-000000000001' FROM private.crm_requests WHERE title='Lifecycle request'),true),
 ('terminal and final revision',(SELECT stage_id='61000000-0000-4000-8000-000000000003' AND revision=4 FROM private.crm_requests WHERE title='Lifecycle request'),true),
 ('creation and four transitions audited',(SELECT count(*)=5 FROM private.crm_request_events e JOIN private.crm_requests q ON q.id=e.request_id WHERE q.title='Lifecycle request'),true),
 ('old request version unchanged',(SELECT version_id='50000000-0000-4000-8000-000000000001' FROM private.crm_requests WHERE id='70000000-0000-4000-8000-000000000001'),true);
DO $test$
DECLARE failed text;
BEGIN
 SELECT string_agg(name,', ' ORDER BY name) INTO failed FROM lifecycle_results WHERE actual IS DISTINCT FROM expected;
 IF failed IS NOT NULL THEN RAISE EXCEPTION 'Lifecycle checks failed: %',failed; END IF;
END $test$;
SELECT count(*) AS lifecycle_boolean_checks FROM lifecycle_results;
