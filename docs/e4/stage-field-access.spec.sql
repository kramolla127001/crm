\ir stage-field-access.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; hidden_role text; pr uuid; ver uuid;
 st uuid:=gen_random_uuid(); work uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid();
 q uuid; op uuid:=gen_random_uuid(); v jsonb; graph jsonb; fields jsonb; detail text;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT slug INTO STRICT hidden_role FROM public.app_roles WHERE name='Custom field restricted fixture';
 fields:=jsonb_build_array(
  jsonb_build_object('key','budget','label','Budget fixture','kind','decimal','options','[]'::jsonb,'view_roles','[]'::jsonb,'edit_roles','[]'::jsonb,'required_at_create',true,
   'stage_access',jsonb_build_array(jsonb_build_object('stage_id',st,'role_slug',role_id,'mode','edit'),jsonb_build_object('stage_id',work,'role_slug',role_id,'mode','hidden'),jsonb_build_object('stage_id',fin,'role_slug',role_id,'mode','edit'))),
  jsonb_build_object('key','note','label','Note fixture','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),
   'stage_access',jsonb_build_array(jsonb_build_object('stage_id',work,'role_slug',role_id,'mode','read'))),
  jsonb_build_object('key','secret','label','Hidden stage label','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),
   'stage_access',jsonb_build_array(jsonb_build_object('stage_id',st,'role_slug',role_id,'mode','hidden'),jsonb_build_object('stage_id',work,'role_slug',role_id,'mode','hidden'))));
 graph:=jsonb_build_object('stages',jsonb_build_array(
  jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),
  jsonb_build_object('id',work,'name','Work','is_initial',false,'is_terminal',false),
  jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(
  jsonb_build_object('from_stage_id',st,'to_stage_id',work,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)),
  jsonb_build_object('from_stage_id',work,'to_stage_id',st,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id)),
  jsonb_build_object('from_stage_id',work,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'required_field_keys',jsonb_build_array('secret'))),'fields',fields);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid stage override',jsonb_set(graph,'{fields,0,stage_access,0,stage_id}',to_jsonb(gen_random_uuid())));RAISE EXCEPTION 'Unknown stage accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid stage override',jsonb_set(graph,'{fields,0,stage_access,0,mode}','"inherit"'));RAISE EXCEPTION 'Persisted inherit accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid stage override',jsonb_set(graph,'{fields,0,stage_access}',(fields->0->'stage_access')||jsonb_build_array(fields->0->'stage_access'->0)));RAISE EXCEPTION 'Duplicate override accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid stage override',jsonb_set(graph,'{fields,0,stage_access,0,mode}','"hidden"'));RAISE EXCEPTION 'Impossible required initial field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Stage field access fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF jsonb_array_length(v#>'{fields,0,stage_access}')<>3 THEN RAISE EXCEPTION 'Override configuration missing';END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,graph-'fields');rev:=rev+1;
 IF jsonb_array_length(v#>'{fields,0,stage_access}')<>3 THEN RAISE EXCEPTION 'Omitted fields lost overrides';END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 BEGIN UPDATE private.crm_field_stage_access SET access_mode='read' WHERE version_id=ver;RAISE EXCEPTION 'Published override mutable';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 IF private.crm_effective_field_access(ver,st,'budget',role_id)<>'edit' OR private.crm_effective_field_access(ver,work,'budget',role_id)<>'hidden' OR private.crm_effective_field_access(ver,work,'note',role_id)<>'read' OR private.crm_effective_field_access(ver,st,'note',role_id)<>'edit' OR private.crm_effective_field_access(ver,st,'budget',hidden_role)<>'hidden' THEN RAISE EXCEPTION 'Combined policy resolution';END IF;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_create_field_options('published-access-staff',pr,NULL,NULL);
 IF v->>'blocked'<>'false' OR jsonb_array_length(v->'items')<>2 OR v::text LIKE '%Hidden stage label%' THEN RAISE EXCEPTION 'Initial overrides projection';END IF;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Stage access request','',ARRAY[]::uuid[],NULL,ver,'{"budget":"0","secret":"no"}');RAISE EXCEPTION 'Hidden initial field write accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Stage access request','',ARRAY[]::uuid[],NULL,ver,'{"budget":"0","note":"start"}');
 q:=(v->>'id')::uuid;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'key'='budget' AND x->>'value'='0' AND x->>'editable'='true') OR v::text LIKE '%Hidden stage label%' THEN RAISE EXCEPTION 'Initial access widening';END IF;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,0,work,false);
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF jsonb_array_length(v->'items')<>1 OR v#>>'{items,0,key}'<>'note' OR v#>>'{items,0,editable}'<>'false' THEN RAISE EXCEPTION 'Stage restriction projection';END IF;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,1,'{"budget":"1"}');RAISE EXCEPTION 'Hidden field edit accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,1,'{"note":"no"}');RAISE EXCEPTION 'Read-only edit accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'to_stage_id'=fin::text AND x->>'blocked_reason'='fields' AND x->'missing_required_fields'='[]'::jsonb) OR v::text LIKE '%Hidden stage label%' THEN RAISE EXCEPTION 'Hidden transition requirement disclosed';END IF;
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q,1,fin,false);RAISE EXCEPTION 'Hidden condition bypassed';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS detail=PG_EXCEPTION_DETAIL;IF detail IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 v:=public.local_crm_request_create_configured('published-access-staff',op,pr,NULL,NULL,'Stage access request','',ARRAY[]::uuid[],NULL,ver,'{"budget":"0","note":"start"}');
 IF v->>'replayed'<>'true' OR v->>'id'<>q::text THEN RAISE EXCEPTION 'Initial receipt stage semantics';END IF;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,1,st,false);
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'key'='budget' AND x->>'value'='0' AND x->>'editable'='true') THEN RAISE EXCEPTION 'Value lost on hidden stage';END IF;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,1,'{"budget":"2"}');RAISE EXCEPTION 'Stale stage edit accepted';EXCEPTION WHEN serialization_failure THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.edit_fields',ARRAY[]::text[],ARRAY[]::uuid[]);rev:=rev+1;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'editable'='true') THEN RAISE EXCEPTION 'Override bypassed scoped edit permission';END IF;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,2,'{"budget":"1"}');RAISE EXCEPTION 'Revoked scoped edit accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.edit_fields',ARRAY['created'],ARRAY[]::uuid[]);
 RESET ROLE;
 IF (SELECT value FROM private.crm_request_field_values WHERE request_id=q AND field_key='budget') IS DISTINCT FROM '"0"'::jsonb OR (SELECT revision FROM private.crm_requests WHERE id=q)<>2 THEN RAISE EXCEPTION 'Rejected write mutated data';END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='private.crm_field_stage_access'::regclass) OR has_table_privilege('service_role','private.crm_field_stage_access','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('authenticated','private.crm_effective_field_access(uuid,uuid,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Stage access ACL';END IF;
END $test$;
SELECT 'E4.3 combined stage field access, privacy, admission, replay and scoped mutation assertions passed' AS result;
