\ir required-fields.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; hidden_role text; pr uuid; ver uuid; next_ver uuid; st uuid:=gen_random_uuid(); work uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid(); q uuid; q2 uuid; v jsonb; graph jsonb; fields jsonb; op uuid:=gen_random_uuid(); board uuid; c1 uuid:=gen_random_uuid();c2 uuid:=gen_random_uuid();c3 uuid:=gen_random_uuid(); d text;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff'); SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT slug INTO STRICT hidden_role FROM public.app_roles WHERE name='Custom field restricted fixture';
 fields:=jsonb_build_array(
 jsonb_build_object('key','reference','label','Reference','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),'required_at_create',true),
 jsonb_build_object('key','budget','label','Budget','kind','decimal','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),'required_at_create',true),
 jsonb_build_object('key','reviewed','label','Reviewed','kind','boolean','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),'required_at_create',true),
 jsonb_build_object('key','result','label','Result','kind','multiline','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','secret','label','Hidden fixture label','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(hidden_role),'edit_roles',jsonb_build_array(hidden_role)));
 graph:=jsonb_build_object('stages',jsonb_build_array(
 jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),
 jsonb_build_object('id',work,'name','Work','is_initial',false,'is_terminal',false),
 jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(
 jsonb_build_object('from_stage_id',st,'to_stage_id',work,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'required_field_keys',jsonb_build_array('result')),
 jsonb_build_object('from_stage_id',work,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'required_field_keys',jsonb_build_array('secret'))),'fields',fields);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid requirements fixture',jsonb_set(graph,'{transitions,0,required_field_keys}','["missing"]'));RAISE EXCEPTION 'Unknown required field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Duplicate requirements fixture',jsonb_set(graph,'{transitions,0,required_field_keys}','["result","result"]'));RAISE EXCEPTION 'Duplicate required field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'No editor fixture',jsonb_set(graph,'{fields,0,edit_roles}','[]'));RAISE EXCEPTION 'Uneditable admission field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Required fields fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF v#>>'{fields,0,required_at_create}' IS DISTINCT FROM 'true' OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'from_stage_id'=st::text AND x->'required_field_keys'='["result"]') THEN RAISE EXCEPTION 'Required config missing';END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'Required fields board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(st)),jsonb_build_object('id',c2,'name','Work','stage_ids',jsonb_build_array(work)),jsonb_build_object('id',c3,'name','Done','stage_ids',jsonb_build_array(fin))),ARRAY[role_id]);
 board:=(v->>'id')::uuid;rev:=rev+1;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_create_field_options('published-access-staff',pr,NULL,NULL);
 IF v->>'version_id' IS DISTINCT FROM ver::text OR v->>'blocked' IS DISTINCT FROM 'false' OR jsonb_array_length(v->'items')<>4 OR v::text LIKE '%Hidden fixture label%' THEN RAISE EXCEPTION 'Initial options privacy';END IF;
 BEGIN PERFORM public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Old creation bypass','');RAISE EXCEPTION 'Missing creation requirements accepted';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reference":"abc","budget":"0"}');RAISE EXCEPTION 'Missing boolean accepted';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reference":"abc","budget":"0","reviewed":false,"secret":"forbidden"}');RAISE EXCEPTION 'Hidden creation value accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reference":"abc","budget":"0","reviewed":false}');
 q:=(v->>'id')::uuid;
 IF v->>'revision' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'Atomic creation revision';END IF;
 v:=public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reviewed":false,"budget":"0","reference":"abc"}');
 IF v->>'id' IS DISTINCT FROM q::text OR v->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Creation receipt replay';END IF;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reference":"different","budget":"0","reviewed":false}');RAISE EXCEPTION 'Changed creation payload accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'key'='reviewed' AND x->'value'='false'::jsonb) THEN RAISE EXCEPTION 'False not persisted';END IF;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,c1,0);
 IF v#>>'{choices,0,blocked_reason}' IS DISTINCT FROM 'fields' OR v#>>'{choices,0,missing_required_fields,0,key}' IS DISTINCT FROM 'result' THEN RAISE EXCEPTION 'Board missing field restriction';END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,0,work,false);RAISE EXCEPTION 'Board bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 BEGIN PERFORM public.local_crm_request_transition_checked_override('published-access-staff',q,0,work,false,'No bypass');RAISE EXCEPTION 'Override bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,jsonb_build_object('result',chr(9)||chr(10)));RAISE EXCEPTION 'Whitespace accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"result":"Ready","reference":null}');
 PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,1,work,false);
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'fields' OR v::text LIKE '%Hidden fixture label%' OR v::text LIKE '%"secret"%' OR v#>'{transitions,0,missing_required_fields}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'Hidden transition condition disclosure';END IF;
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q,2,fin,false);RAISE EXCEPTION 'Hidden requirement bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 -- Revoke field edit and ensure creation options do not expose definitions.
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.edit_fields',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 v:=public.local_crm_request_create_field_options('published-access-staff',pr,NULL,NULL);
 IF v->>'blocked' IS DISTINCT FROM 'true' OR v->'items'<>'[]'::jsonb THEN RAISE EXCEPTION 'Creation options leak without grant';END IF;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reference":"abc","budget":"0","reviewed":false}');RAISE EXCEPTION 'Revoked initial edit replay allowed';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.edit_fields',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 RESET ROLE;
 -- Second version is intentionally simpler. Existing requests keep old rules.
 st:=gen_random_uuid();fin:=gen_random_uuid();
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,NULL,NULL,jsonb_build_object(
 'stages',jsonb_build_array(jsonb_build_object('id',st,'name','New start','is_initial',true,'is_terminal',false),jsonb_build_object('id',fin,'name','New done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',st,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id))),'fields','[]'::jsonb));
 next_ver:=(v->>'version_id')::uuid;rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,next_ver);
 SET LOCAL ROLE service_role;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Stale version request','',ARRAY[]::uuid[],NULL,ver,'{}');RAISE EXCEPTION 'Stale form accepted';EXCEPTION WHEN serialization_failure THEN NULL;END;
 v:=public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Configured request','',ARRAY[]::uuid[],NULL,ver,'{"reference":"abc","budget":"0","reviewed":false}');
 IF v->>'replayed' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Old receipt lost after publication';END IF;
 q2:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'New version request','',ARRAY[]::uuid[],NULL,next_ver,'{}')->>'id')::uuid;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q2,0,fin,false);
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_requests WHERE title='Configured request')<>1 OR EXISTS(SELECT 1 FROM private.crm_requests WHERE title IN ('Old creation bypass','Stale version request')) THEN RAISE EXCEPTION 'Creation rollback/idempotency';END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q AND version_id=ver AND stage_id=work AND revision=2) THEN RAISE EXCEPTION 'Failed transition mutated request';END IF;
 IF has_function_privilege('authenticated','public.local_crm_request_create_configured(text,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb)','EXECUTE') OR has_function_privilege('anon','public.local_crm_request_create_field_options(text,uuid,uuid,uuid)','EXECUTE') THEN RAISE EXCEPTION 'Configured creation ACL';END IF;
END $test$;
SELECT 'E4 required admission, per-edge guards, privacy, version pinning and idempotent creation assertions passed' AS result;
