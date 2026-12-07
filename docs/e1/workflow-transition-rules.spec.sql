-- Isolated tests, after workflow-lifecycle.spec.sql.
\ir workflow-transition-rules.candidate.sql
-- Create a new version, not an edit of published definitions.
INSERT INTO private.crm_process_versions(id,process_id,version_no) VALUES
 ('52000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001',5);
INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal) VALUES
 ('62000000-0000-4000-8000-000000000001','52000000-0000-4000-8000-000000000001','New',0,true,false),
 ('62000000-0000-4000-8000-000000000002','52000000-0000-4000-8000-000000000001','Review',1,false,false),
 ('62000000-0000-4000-8000-000000000003','52000000-0000-4000-8000-000000000001','Done',2,false,true);
INSERT INTO private.crm_process_transitions(version_id,from_stage_id,to_stage_id,require_description,require_participant,require_confirmation) VALUES
 ('52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002',true,true,true),
 ('52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003',false,false,false);
SELECT public.local_crm_publish_process('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001');
SELECT public.local_crm_transition_access_set('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002',ARRAY['custom_a','custom_a']);
CREATE TEMP TABLE rules_results(name text PRIMARY KEY,actual boolean,expected boolean NOT NULL);
INSERT INTO rules_results VALUES
 ('old broad signature removed',to_regprocedure('public.local_crm_request_transition(text,uuid,bigint,uuid)') IS NULL,true),
 ('checked RPC service-only ACL',has_function_privilege('service_role','public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean)','EXECUTE') AND NOT has_function_privilege('authenticated','public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean)','EXECUTE') AND NOT has_function_privilege('anon','public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean)','EXECUTE'),true),
 ('duplicate role selection normalized',(SELECT count(*)=1 FROM private.crm_transition_role_grants WHERE version_id='52000000-0000-4000-8000-000000000001'),true),
 ('grant audit recorded',EXISTS(SELECT 1 FROM private.e1_admin_audit WHERE action='transition.access.set' AND current_value='["custom_a"]'::jsonb),true),
 ('grant table RLS',(SELECT relrowsecurity FROM pg_class WHERE oid='private.crm_transition_role_grants'::regclass),true),
 ('grant table direct access denied',NOT EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r WHERE has_table_privilege(r,'private.crm_transition_role_grants','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')),true);
DO $test$
BEGIN
 BEGIN
  UPDATE private.crm_process_transitions SET require_confirmation=false WHERE version_id='52000000-0000-4000-8000-000000000001';
  RAISE EXCEPTION 'published conditions mutable'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_transition_access_set('fixture-token-1',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003',ARRAY['custom_a']);
  RAISE EXCEPTION 'self grant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_transition_access_set('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003',ARRAY['missing_role']);
  RAISE EXCEPTION 'unknown role'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $test$;
-- Fixture-only privileged insertion of participant/description; actual
-- assignment and field editing must use their own authorized RPCs later.
SELECT private.e1_admin_set_task_grant('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'custom_a','tasks.edit_description',ARRAY['created'],ARRAY[]::uuid[]);
SELECT public.local_crm_request_create('fixture-token-1','40000000-0000-4000-8000-000000000001',null,null,'Rules request','');
SET ROLE service_role;
DO $test$
DECLARE q uuid;
BEGIN
 -- No direct table SELECT for service; obtain ID by creating a second fixture.
 q:=(public.local_crm_request_create('fixture-token-1','40000000-0000-4000-8000-000000000001',null,null,'Rules empty','')->>'id')::uuid;
 BEGIN
  PERFORM public.local_crm_request_transition_checked('fixture-token-1',q,0,'62000000-0000-4000-8000-000000000002',true);
  RAISE EXCEPTION 'empty description allowed'; EXCEPTION WHEN invalid_parameter_value THEN
   IF SQLERRM<>'Description required' THEN RAISE; END IF;
 END;
 PERFORM public.local_crm_request_edit_description('fixture-token-1',q,0,'Filled');
 BEGIN
  PERFORM public.local_crm_request_transition_checked('fixture-token-1',q,1,'62000000-0000-4000-8000-000000000002',true);
  RAISE EXCEPTION 'missing participant allowed'; EXCEPTION WHEN invalid_parameter_value THEN
   IF SQLERRM<>'Active participant required' THEN RAISE; END IF;
 END;
END $test$;
RESET ROLE;
INSERT INTO private.crm_request_participants(request_id,user_id)
 SELECT id,'00000000-0000-4000-8000-000000000002' FROM private.crm_requests WHERE title='Rules empty';
DO $test$
DECLARE q uuid; v jsonb;
BEGIN
 SELECT id INTO q FROM private.crm_requests WHERE title='Rules empty';
 BEGIN
  PERFORM public.local_crm_request_transition_checked('fixture-token-1',q,1,'62000000-0000-4000-8000-000000000002',false);
  RAISE EXCEPTION 'missing confirmation allowed'; EXCEPTION WHEN invalid_parameter_value THEN
   IF SQLERRM<>'Confirmation required' THEN RAISE; END IF;
 END;
 v:=public.local_crm_request_transition_checked('fixture-token-1',q,1,'62000000-0000-4000-8000-000000000002',true);
 IF v->>'revision' IS DISTINCT FROM '2' THEN RAISE EXCEPTION 'checked transition result'; END IF;
 BEGIN
  PERFORM public.local_crm_request_transition_checked('fixture-token-1',q,2,'62000000-0000-4000-8000-000000000003',true);
  RAISE EXCEPTION 'ungranted edge allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
-- Grant then revoke the edge after publication without editing the graph.
SELECT public.local_crm_transition_access_set('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003',ARRAY['custom_a']);
SELECT public.local_crm_transition_access_set('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003',ARRAY[]::text[]);
DO $test$
DECLARE q uuid;
BEGIN
 SELECT id INTO q FROM private.crm_requests WHERE title='Rules empty';
 BEGIN
  PERFORM public.local_crm_request_transition_checked('fixture-token-1',q,2,'62000000-0000-4000-8000-000000000003',true);
  RAISE EXCEPTION 'revoked edge allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
SELECT public.local_crm_transition_access_set('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','62000000-0000-4000-8000-000000000003',ARRAY['custom_a']);
DO $test$
DECLARE q uuid; v jsonb;
BEGIN
 SELECT id INTO q FROM private.crm_requests WHERE title='Rules empty';
 v:=public.local_crm_request_transition_checked('fixture-token-1',q,2,'62000000-0000-4000-8000-000000000003',false);
 IF v->>'revision' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'unconditional edge result'; END IF;
END $test$;
INSERT INTO rules_results VALUES
 ('only valid writes recorded',(SELECT revision=3 AND stage_id='62000000-0000-4000-8000-000000000003' FROM private.crm_requests WHERE title='Rules empty'),true),
 ('four events including create and edit',(SELECT count(*)=4 FROM private.crm_request_events e JOIN private.crm_requests q ON q.id=e.request_id WHERE q.title='Rules empty'),true),
 ('required confirmation audited',EXISTS(SELECT 1 FROM private.crm_request_events e JOIN private.crm_requests q ON q.id=e.request_id WHERE q.title='Rules empty' AND e.revision=2 AND e.changed_fields->>'confirmed'='true'),true),
 ('unchanged fixture untouched',(SELECT revision=0 FROM private.crm_requests WHERE title='Rules request'),true);
DO $test$
DECLARE failed text;
BEGIN
 SELECT string_agg(name,', ' ORDER BY name) INTO failed FROM rules_results WHERE actual IS DISTINCT FROM expected;
 IF failed IS NOT NULL THEN RAISE EXCEPTION 'Transition rules checks failed: %',failed; END IF;
END $test$;
SELECT count(*) AS transition_rule_boolean_checks FROM rules_results;
