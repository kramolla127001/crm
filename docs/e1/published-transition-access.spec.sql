-- Test the published-edge permission contract after idempotent creation.
DO $test$
DECLARE rev bigint; staff uuid:=gen_random_uuid(); role_id text; v jsonb; pr uuid; ver uuid;
 s uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); q uuid; before_graph jsonb; after_graph jsonb;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 v:=public.local_crm_role_create('fixture-token-3',rev,'Published access fixture role');role_id:=v#>>'{role,slug}';rev:=rev+1;
 INSERT INTO public.app_users(id) VALUES(staff);
 INSERT INTO public.profiles(id,role,active) VALUES(staff,role_id,true);
 INSERT INTO private.app_sessions(token_digest,user_id,expires_at) VALUES(encode(extensions.digest('published-access-staff','sha256'),'hex'),staff,now()+interval '1 hour');
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,null,null,'Published access fixture process',jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',s,'name','Start','is_initial',true,'is_terminal',false),jsonb_build_object('id',e,'name','End','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',s,'to_stage_id',e,'require_description',true,'require_participant',false,'require_confirmation',true,'allowed_roles',jsonb_build_array(role_id)))));
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.create',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'tasks.view_details',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.transition',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,null,null,'Published access fixture','Ready')->>'id')::uuid;
 before_graph:=public.local_crm_process_editor_get('fixture-token-3',ver);
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,to_stage_id}' IS DISTINCT FROM e::text THEN RAISE EXCEPTION 'initial transition unavailable'; END IF;
 BEGIN
 PERFORM public.local_crm_transition_access_set('published-access-staff',rev,ver,s,e,ARRAY[]::text[]);RAISE EXCEPTION 'nonowner grant mutation';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_transition_access_set('fixture-token-3',rev-1,ver,s,e,ARRAY[]::text[]);RAISE EXCEPTION 'stale grant mutation';EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
 PERFORM public.local_crm_transition_access_set('fixture-token-3',rev,ver,s,e,ARRAY['superuser']);RAISE EXCEPTION 'system role accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF public.local_crm_process_editor_get('fixture-token-3',ver) IS DISTINCT FROM before_graph THEN RAISE EXCEPTION 'rejected mutations changed graph'; END IF;
 PERFORM public.local_crm_transition_access_set('fixture-token-3',rev,ver,s,e,ARRAY[]::text[]);rev:=rev+1;
 after_graph:=public.local_crm_process_editor_get('fixture-token-3',ver);
 IF after_graph->>'configuration_revision' IS DISTINCT FROM rev::text OR after_graph#>'{transitions,0,allowed_roles}' IS DISTINCT FROM '[]'::jsonb
 OR (after_graph-'configuration_revision')#-'{transitions,0,allowed_roles}' IS DISTINCT FROM (before_graph-'configuration_revision')#-'{transitions,0,allowed_roles}'
 THEN RAISE EXCEPTION 'published graph mutated beyond access'; END IF;
 IF public.local_crm_request_detail('published-access-staff',q)->'transitions' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'revoked choice shown'; END IF;
 BEGIN
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,0,e,true);RAISE EXCEPTION 'revoked transition allowed';EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM public.local_crm_transition_access_set('fixture-token-3',rev,ver,s,e,ARRAY[role_id]);rev:=rev+1;
 IF public.local_crm_request_detail('published-access-staff',q)#>>'{transitions,0,to_stage_id}' IS DISTINCT FROM e::text THEN RAISE EXCEPTION 'restored choice missing'; END IF;
 BEGIN
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,0,e,false);RAISE EXCEPTION 'confirmation bypass';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_request_transition_checked('published-access-staff',q,0,e,true);
 IF v->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'transition result'; END IF;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_request_events WHERE request_id=q)<>2
 OR (SELECT count(*) FROM private.e1_admin_audit WHERE action='transition.access.set' AND revision IN (rev-1,rev))<>2
 THEN RAISE EXCEPTION 'audit or events'; END IF;
 IF has_function_privilege('anon','public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[])','EXECUTE')
 OR has_function_privilege('authenticated','public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[])','EXECUTE')
 OR NOT has_function_privilege('service_role','public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[])','EXECUTE')
 THEN RAISE EXCEPTION 'access API ACL'; END IF;
END $test$;
SELECT 'published transition access assertions passed' AS result;
