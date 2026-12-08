\ir form-tabs.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; hidden_role text; pr uuid; ver uuid;
 st uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid(); q uuid; v jsonb; graph jsonb; fields jsonb; layout jsonb;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT slug INTO STRICT hidden_role FROM public.app_roles WHERE name='Custom field restricted fixture';
 fields:=jsonb_build_array(
  jsonb_build_object('key','first','label','First field','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id),'required_at_create',true,'detail_section','Legacy'),
  jsonb_build_object('key','second','label','Second field','kind','boolean','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
  jsonb_build_object('key','third','label','Third field','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
  jsonb_build_object('key','secret','label','Hidden field','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(hidden_role),'edit_roles',jsonb_build_array(hidden_role)));
 layout:='{"detail":[{"id":"work","label":"Work","sections":[{"id":"second","label":"Same label","field_keys":["second"]},{"id":"first","label":"Same label","field_keys":["first"]}]},{"id":"hidden","label":"Private tab","sections":[{"id":"hidden_section","label":"Private section","field_keys":["secret"]}]}],"create":[{"id":"admission","label":"Admission","sections":[{"id":"create_first","label":"Registration","field_keys":["first"]}]}]}'::jsonb;
 graph:=jsonb_build_object('stages',jsonb_build_array(
  jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),
  jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',st,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id))),'fields',fields,'form_layout',layout);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid tabs',jsonb_set(graph,'{form_layout,detail,0,sections,0,field_keys}','["missing"]'));RAISE EXCEPTION 'Unknown field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid tabs',jsonb_set(graph,'{form_layout,detail,0,sections,0,field_keys}','["first"]'));RAISE EXCEPTION 'Duplicate field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid tabs',jsonb_set(graph,'{form_layout,detail,0,sections,0,id}','"first"'));RAISE EXCEPTION 'Duplicate section accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid tabs',jsonb_set(graph,'{form_layout,create}','null'));RAISE EXCEPTION 'Null form accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Explicit form layout fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF v->'form_layout' IS DISTINCT FROM layout THEN RAISE EXCEPTION 'Layout snapshot incorrect';END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,graph-'form_layout');rev:=rev+1;
 IF v->'form_layout' IS DISTINCT FROM layout THEN RAISE EXCEPTION 'Omitted layout lost';END IF;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,jsonb_set(graph-'form_layout','{fields}',fields-0));RAISE EXCEPTION 'Stale layout reference accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);
 BEGIN UPDATE private.crm_process_versions SET form_layout='{}' WHERE id=ver;RAISE EXCEPTION 'Published layout mutable';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_request_create_field_options('published-access-staff',pr,NULL,NULL);
 IF v->>'blocked'<>'false' OR jsonb_array_length(v->'items')<>3 OR v#>>'{items,0,key}'<>'first' OR v#>>'{items,0,tab_id}'<>'admission' OR v#>>'{items,0,required}'<>'true' OR v#>>'{items,1,key}'<>'second' OR v#>>'{items,1,section}'<>'' OR v::text LIKE '%Private%' THEN RAISE EXCEPTION 'Creation tab projection';END IF;
 q:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Explicit layout fixture','',ARRAY[]::uuid[],NULL,ver,'{"first":"hello","second":false}')->>'id')::uuid;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF jsonb_array_length(v->'items')<>3 OR v#>>'{items,0,key}'<>'second' OR v#>>'{items,0,section_id}'<>'second' OR v#>>'{items,0,value}'<>'false' OR v#>>'{items,1,section_id}'<>'first' OR v#>>'{items,2,key}'<>'third' OR v::text LIKE '%Private%' THEN RAISE EXCEPTION 'Detail tab projection';END IF;
 RESET ROLE;
 IF has_table_privilege('service_role','private.crm_process_versions','SELECT,INSERT,UPDATE,DELETE') OR has_function_privilege('authenticated','private.crm_apply_form_layout(jsonb,text,jsonb)','EXECUTE') OR has_function_privilege('service_role','private.crm_validate_form_layout(uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Layout ACL';END IF;
END $test$;
SELECT 'E4.4b explicit form tabs, section identity, independent contexts, validation and privacy assertions passed' AS result;
