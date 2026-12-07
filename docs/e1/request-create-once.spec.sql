-- Run after participant/history fixtures.
\ir request-create-once.candidate.sql
DO $test$
DECLARE v_actor uuid; v_pr uuid; v_role text; v_rev bigint; v_key uuid:=gen_random_uuid(); v_other_key uuid:=gen_random_uuid(); a jsonb; b jsonb; v_other jsonb; v_id uuid;
BEGIN
 v_actor:=private.local_actor('workspace-staff');
 SELECT role INTO v_role FROM public.profiles WHERE id=v_actor;
 SELECT id INTO v_pr FROM private.e1_processes WHERE name='Workspace test process';
 IF v_actor IS NULL OR v_pr IS NULL THEN RAISE EXCEPTION 'missing fixtures'; END IF;
 SET LOCAL ROLE service_role;
 a:=public.local_crm_request_create_once('workspace-staff',v_key,v_pr,null,null,'  Once fixture  ','Text');
 b:=public.local_crm_request_create_once('workspace-staff',v_key,v_pr,null,null,'Once fixture','Text');
 IF a->>'replayed' IS DISTINCT FROM 'false' OR b->>'replayed' IS DISTINCT FROM 'true'
 OR a-'replayed' IS DISTINCT FROM b-'replayed' THEN RAISE EXCEPTION 'receipt replay'; END IF;
 v_id:=(a->>'id')::uuid;
 BEGIN
 PERFORM public.local_crm_request_create_once('workspace-staff',v_key,v_pr,null,null,'Once fixture','Different');
 RAISE EXCEPTION 'changed payload accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_request_create_once('invalid',v_key,v_pr,null,null,'Once fixture','Text');
 RAISE EXCEPTION 'invalid session accepted'; EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_request_create_once('workspace-staff',null,v_pr,null,null,'Once fixture','Text');
 RAISE EXCEPTION 'null key accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v_other:=public.local_crm_request_create_once('participant-target',v_key,v_pr,null,null,'Once fixture','Text');
 IF v_other->>'id' IS NOT DISTINCT FROM a->>'id' OR v_other->>'replayed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'cross-actor replay'; END IF;
 b:=public.local_crm_request_create_once('workspace-staff',v_other_key,v_pr,null,null,'Once fixture','Text');
 IF b->>'id' IS NOT DISTINCT FROM a->>'id' THEN RAISE EXCEPTION 'different operation merged'; END IF;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_requests WHERE created_by=v_actor AND title='Once fixture')<>2
 OR (SELECT count(*) FROM private.crm_request_events WHERE request_id=v_id)<>1
 OR (SELECT count(*) FROM private.crm_request_creation_keys WHERE actor_id=v_actor AND operation_id=v_key AND request_id=v_id)<>1
 THEN RAISE EXCEPTION 'duplicate write or missing receipt'; END IF;
 SELECT revision INTO v_rev FROM private.e1_admin_state WHERE singleton;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',v_rev,v_role,'tasks.create',ARRAY[]::text[],ARRAY[]::uuid[]);
 BEGIN
 PERFORM public.local_crm_request_create_once('workspace-staff',v_key,v_pr,null,null,'Once fixture','Text');
 RAISE EXCEPTION 'revoked create replay accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF has_function_privilege('service_role','public.local_crm_request_create(text,uuid,uuid,uuid,text,text)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text)','EXECUTE')
 OR has_function_privilege('anon','public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text)','EXECUTE')
 OR has_function_privilege('authenticated','public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text)','EXECUTE')
 OR has_table_privilege('service_role','private.crm_request_creation_keys','SELECT,INSERT,UPDATE,DELETE')
 OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='private.crm_request_creation_keys'::regclass)
 THEN RAISE EXCEPTION 'receipt ACL'; END IF;
END $test$;
SELECT 'idempotent creation assertions passed' AS result;
