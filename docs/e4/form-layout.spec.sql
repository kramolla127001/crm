\ir form-layout.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; hidden_role text; pr uuid; ver uuid;
 st uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid(); q uuid; v jsonb; graph jsonb; fields jsonb; error_detail text;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT slug INTO STRICT hidden_role FROM public.app_roles WHERE name='Custom field restricted fixture';
 fields:=jsonb_build_array(
  jsonb_build_object('key','first','label','First field','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),'required_at_create',true,'detail_section','Details','create_section','Admission','create_position',20,'help_text','Visible help'),
  jsonb_build_object('key','second','label','Second field','kind','boolean','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),'detail_section','Results','create_section',NULL,'create_position',0),
  jsonb_build_object('key','private_value','label','Hidden field','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(hidden_role),'edit_roles',jsonb_build_array(hidden_role),'detail_section','Private detail section','create_section','Private admission section','help_text','Private help'));
 graph:=jsonb_build_object('stages',jsonb_build_array(
  jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),
  jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',st,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id))),'fields',fields);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid form layout',jsonb_set(graph,'{fields,0,create_position}','1.5'));RAISE EXCEPTION 'Fractional order accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid form layout',jsonb_set(graph,'{fields,0,help_text}',to_jsonb(repeat('x',1001))));RAISE EXCEPTION 'Long help accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid form layout',jsonb_set(graph,'{fields,0,create_section}','{}'));RAISE EXCEPTION 'Object section accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Form layout fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF v#>>'{fields,0,create_section}'<>'Admission' OR v#>>'{fields,0,help_text}'<>'Visible help' OR v#>>'{fields,1,create_position}'<>'0' THEN RAISE EXCEPTION 'Layout snapshot incorrect';END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);
 BEGIN UPDATE private.crm_field_definitions SET detail_section='Modified' WHERE version_id=ver;RAISE EXCEPTION 'Published layout mutable';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_create_field_options('published-access-staff',pr,NULL,NULL);
 IF v->>'blocked'<>'false' OR jsonb_array_length(v->'items')<>2 OR v#>>'{items,0,key}'<>'second' OR v#>>'{items,0,section}'<>'Results' OR v#>>'{items,1,section}'<>'Admission' OR v#>>'{items,1,help_text}'<>'Visible help' OR v#>>'{items,1,required}'<>'true' OR v::text LIKE '%Private%' THEN RAISE EXCEPTION 'Creation layout projection';END IF;
 BEGIN PERFORM public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Missing required layout field','',ARRAY[]::uuid[],NULL,ver,'{}');RAISE EXCEPTION 'Layout bypassed required field';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS error_detail=PG_EXCEPTION_DETAIL;IF error_detail IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 q:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Layout fixture request','',ARRAY[]::uuid[],NULL,ver,'{"first":"hello","second":false}')->>'id')::uuid;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF jsonb_array_length(v->'items')<>2 OR v#>>'{items,0,key}'<>'first' OR v#>>'{items,0,section}'<>'Details' OR v#>>'{items,1,section}'<>'Results' OR v#>>'{items,1,value}'<>'false' OR v::text LIKE '%Private%' THEN RAISE EXCEPTION 'Detail layout projection';END IF;
 RESET ROLE;
 IF has_table_privilege('authenticated','private.crm_field_definitions','SELECT') OR has_table_privilege('service_role','private.crm_field_definitions','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Layout ACL';END IF;
END $test$;
SELECT 'E4.4 form metadata, independent ordering, hidden projection and published immutability assertions passed' AS result;
