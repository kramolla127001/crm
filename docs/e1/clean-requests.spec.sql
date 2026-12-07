-- Synthetic data in disposable CI only; requires previous E1 fixtures.
\ir clean-requests.candidate.sql
INSERT INTO private.crm_process_versions(id,process_id,version_no) VALUES
 ('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001',1),
 ('50000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002',1),
 ('50000000-0000-4000-8000-000000000003','40000000-0000-4000-8000-000000000001',2);
INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal) VALUES
 ('60000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','New',0,true,false),
 ('60000000-0000-4000-8000-000000000002','50000000-0000-4000-8000-000000000001','Done',1,false,true),
 ('60000000-0000-4000-8000-000000000003','50000000-0000-4000-8000-000000000002','New',0,true,false),
 ('60000000-0000-4000-8000-000000000004','50000000-0000-4000-8000-000000000003','Draft',0,true,false);
UPDATE private.crm_process_versions SET published_at=now() WHERE version_no=1;
INSERT INTO private.crm_requests(id,title,description,created_by,process_id,version_id,stage_id,department_id,team_id) VALUES
 ('70000000-0000-4000-8000-000000000001','Request A','before','00000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001'),
 ('70000000-0000-4000-8000-000000000002','Request B','','00000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002','50000000-0000-4000-8000-000000000002','60000000-0000-4000-8000-000000000003','20000000-0000-4000-8000-000000000002','30000000-0000-4000-8000-000000000002'),
 ('70000000-0000-4000-8000-000000000003','Closed','','00000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000001','60000000-0000-4000-8000-000000000002',null,null),
 ('70000000-0000-4000-8000-000000000004','Draft version','','00000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','50000000-0000-4000-8000-000000000003','60000000-0000-4000-8000-000000000004',null,null);
INSERT INTO private.crm_request_participants VALUES
 ('70000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
-- Provision only explicit E1 grants using the tested owner path.
SELECT private.e1_admin_set_task_grant('fixture-token-3',6,'custom_a','tasks.edit_description',ARRAY['created'],ARRAY[]::uuid[]);
SELECT private.e1_admin_set_task_grant('fixture-token-3',7,'custom_b','tasks.view_details',ARRAY['assigned'],ARRAY[]::uuid[]);
SELECT private.e1_admin_set_task_grant('fixture-token-3',8,'custom_a','tasks.edit_article',ARRAY['process'],ARRAY['40000000-0000-4000-8000-000000000002']::uuid[]);
-- Existing custom_a priority grant is team; existing custom_b description grant
-- is department. Their respective memberships were tested earlier.
CREATE TEMP TABLE clean_results(name text PRIMARY KEY,actual boolean,expected boolean NOT NULL);
INSERT INTO clean_results VALUES
 ('created matches own request',private.crm_has_request_permission('fixture-token-1','tasks.edit_description','70000000-0000-4000-8000-000000000001'),true),
 ('created excludes other request',private.crm_has_request_permission('fixture-token-1','tasks.edit_description','70000000-0000-4000-8000-000000000002'),false),
 ('assigned independent of initiator',private.crm_has_request_permission('fixture-token-2','tasks.view_details','70000000-0000-4000-8000-000000000001'),true),
 ('initiator alone not assigned',private.crm_has_request_permission('fixture-token-2','tasks.view_details','70000000-0000-4000-8000-000000000002'),false),
 ('team matches',private.crm_has_request_permission('fixture-token-1','tasks.edit_priority','70000000-0000-4000-8000-000000000001'),true),
 ('team does not match revoked membership',private.crm_has_request_permission('fixture-token-1','tasks.edit_priority','70000000-0000-4000-8000-000000000002'),false),
 ('department matches',private.crm_has_request_permission('fixture-token-2','tasks.edit_description','70000000-0000-4000-8000-000000000001'),true),
 ('department excludes other',private.crm_has_request_permission('fixture-token-2','tasks.edit_description','70000000-0000-4000-8000-000000000002'),false),
 ('process B matches',private.crm_has_request_permission('fixture-token-1','tasks.edit_article','70000000-0000-4000-8000-000000000002'),true),
 ('process A not selected',private.crm_has_request_permission('fixture-token-1','tasks.edit_article','70000000-0000-4000-8000-000000000001'),false),
 ('legacy task ID is not a request',private.crm_has_request_permission('fixture-token-1','tasks.edit_description','10000000-0000-4000-8000-000000000001'),false),
 ('owner no implicit access',private.crm_has_request_permission('fixture-token-3','tasks.view_details','70000000-0000-4000-8000-000000000001'),false),
 ('all five tables have RLS',(SELECT count(*)=5 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('crm_process_versions','crm_process_stages','crm_requests','crm_request_participants','crm_request_events') AND c.relrowsecurity),true),
 ('private requests not directly readable by service',has_table_privilege('service_role','private.crm_requests','SELECT'),false),
 ('private event audit not writable by client',has_table_privilege('authenticated','private.crm_request_events','INSERT,UPDATE,DELETE'),false),
 ('RPC write service only',has_function_privilege('service_role','public.local_crm_request_edit_description(text,uuid,bigint,text)','EXECUTE') AND NOT has_function_privilege('anon','public.local_crm_request_edit_description(text,uuid,bigint,text)','EXECUTE') AND NOT has_function_privilege('authenticated','public.local_crm_request_edit_description(text,uuid,bigint,text)','EXECUTE'),true);
DO $test$
BEGIN
 BEGIN
  UPDATE private.crm_requests SET stage_id='60000000-0000-4000-8000-000000000003' WHERE id='70000000-0000-4000-8000-000000000001';
  RAISE EXCEPTION 'cross-version stage accepted'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  UPDATE private.crm_requests SET process_id='40000000-0000-4000-8000-000000000002' WHERE id='70000000-0000-4000-8000-000000000001';
  RAISE EXCEPTION 'cross-process version accepted'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  UPDATE private.crm_process_stages SET name='Changed' WHERE id='60000000-0000-4000-8000-000000000001';
  RAISE EXCEPTION 'published stage mutable'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  UPDATE private.crm_process_versions SET published_at=NULL WHERE id='50000000-0000-4000-8000-000000000001';
  RAISE EXCEPTION 'published version mutable'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END $test$;
SET ROLE service_role;
DO $test$
DECLARE v jsonb;
BEGIN
 v:=public.local_crm_request_summary('fixture-token-2','70000000-0000-4000-8000-000000000001');
 IF v->>'title' IS DISTINCT FROM 'Request A' OR v ? 'description' OR v ? 'created_by' THEN RAISE EXCEPTION 'summary projection'; END IF;
 v:=public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000001',0,'after');
 IF v->>'revision' IS DISTINCT FROM '1' OR v->>'changed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'edit result'; END IF;
 v:=public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000001',1,'after');
 IF v->>'revision' IS DISTINCT FROM '1' OR v->>'changed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'no-op result'; END IF;
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000001',0,'stale');
  RAISE EXCEPTION 'stale write'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000002',0,'forbidden');
  RAISE EXCEPTION 'out-of-scope write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000003',0,'closed');
  RAISE EXCEPTION 'terminal write'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000004',0,'draft');
  RAISE EXCEPTION 'draft write'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000001',1,repeat('x',20001));
  RAISE EXCEPTION 'invalid length'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-7','70000000-0000-4000-8000-000000000001',1,'revoked');
  RAISE EXCEPTION 'revoked session write'; EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
END $test$;
RESET ROLE;
INSERT INTO clean_results VALUES
 ('only allowed write persisted',(SELECT description='after' AND revision=1 FROM private.crm_requests WHERE id='70000000-0000-4000-8000-000000000001'),true),
 ('exactly one event with correct actor and fields',(SELECT count(*)=1 AND bool_and(actor_id='00000000-0000-4000-8000-000000000001' AND revision=1 AND changed_fields='["description"]'::jsonb) FROM private.crm_request_events),true),
 ('denied task unaffected',(SELECT description='' AND revision=0 FROM private.crm_requests WHERE id='70000000-0000-4000-8000-000000000002'),true);
SELECT private.e1_admin_set_task_grant('fixture-token-3',9,'custom_a','tasks.edit_description',ARRAY['all'],ARRAY[]::uuid[]);
INSERT INTO clean_results VALUES
 ('explicit all scope matches other request',private.crm_has_request_permission('fixture-token-1','tasks.edit_description','70000000-0000-4000-8000-000000000002'),true);
SELECT private.e1_admin_set_task_grant('fixture-token-3',10,'custom_a','tasks.edit_description',ARRAY[]::text[],ARRAY[]::uuid[]);
SET ROLE service_role;
DO $test$
BEGIN
 BEGIN
  PERFORM public.local_crm_request_edit_description('fixture-token-1','70000000-0000-4000-8000-000000000001',1,'after revocation');
  RAISE EXCEPTION 'revoked grant write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
RESET ROLE;
DO $test$
DECLARE failed text;
BEGIN
 SELECT string_agg(name,', ' ORDER BY name) INTO failed FROM clean_results WHERE actual IS DISTINCT FROM expected;
 IF failed IS NOT NULL THEN RAISE EXCEPTION 'Clean request checks failed: %',failed; END IF;
END $test$;
SELECT count(*) AS clean_request_boolean_checks FROM clean_results;
