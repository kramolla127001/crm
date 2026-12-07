-- Tests for the owner-only draft rule editor, after transition rules tests.
\ir workflow-rule-editor.candidate.sql
-- The invalid v4 draft exists and is still unpublished; editing its conditions
-- does not make an invalid graph publishable.
SELECT public.local_crm_transition_rules_set('fixture-token-3',(SELECT revision FROM private.e1_admin_state WHERE singleton),
 '51000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000004','61000000-0000-4000-8000-000000000005',true,false,true);
DO $test$
DECLARE rev bigint;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_transitions WHERE version_id='51000000-0000-4000-8000-000000000002'
 AND from_stage_id='61000000-0000-4000-8000-000000000004' AND to_stage_id='61000000-0000-4000-8000-000000000005'
 AND require_description AND NOT require_participant AND require_confirmation)
 THEN RAISE EXCEPTION 'draft conditions not stored'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.e1_admin_audit WHERE revision=rev AND action='transition.rules.set'
 AND current_value='{"require_description":true,"require_participant":false,"require_confirmation":true}'::jsonb)
 THEN RAISE EXCEPTION 'draft audit missing'; END IF;
 BEGIN
  PERFORM public.local_crm_transition_rules_set('fixture-token-1',rev,'51000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000004','61000000-0000-4000-8000-000000000005',false,false,false);
  RAISE EXCEPTION 'nonowner edit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_transition_rules_set('fixture-token-3',rev,'52000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002',false,false,false);
  RAISE EXCEPTION 'published edit'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_transition_rules_set('fixture-token-3',rev,'51000000-0000-4000-8000-000000000002','61000000-0000-4000-8000-000000000004','61000000-0000-4000-8000-000000000005',null,false,false);
  RAISE EXCEPTION 'null rules'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_publish_process('fixture-token-3',rev,'51000000-0000-4000-8000-000000000002');
  RAISE EXCEPTION 'invalid graph published'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 IF (SELECT revision FROM private.e1_admin_state WHERE singleton) IS DISTINCT FROM rev THEN RAISE EXCEPTION 'rejection mutated config'; END IF;
 IF has_function_privilege('authenticated','public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean)','EXECUTE') OR
 has_function_privilege('anon','public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean)','EXECUTE') OR
 NOT has_function_privilege('service_role','public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean)','EXECUTE')
 THEN RAISE EXCEPTION 'editor ACL'; END IF;
END $test$;
SELECT 'draft rule editor assertions passed' AS result;
