\ir condition-groups.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; hidden_role text; pr uuid; ver uuid;
 st uuid:=gen_random_uuid(); work uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid();
 q uuid; q2 uuid; v jsonb; graph jsonb; fields jsonb; common jsonb; groups jsonb; d text;
 board uuid; c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); c3 uuid:=gen_random_uuid();
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT slug INTO STRICT hidden_role FROM public.app_roles WHERE name='Custom field restricted fixture';
 fields:=jsonb_build_array(
 jsonb_build_object('key','budget','label','Budget','kind','decimal','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','reviewed','label','Reviewed','kind','boolean','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','secret','label','Private group label','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(hidden_role),'edit_roles',jsonb_build_array(hidden_role)));
 common:='[{"field_key":"budget","op":"gte","value":"1"}]';
 groups:='[[{"field_key":"reviewed","op":"eq","value":false},{"field_key":"budget","op":"gte","value":"2"}],[{"field_key":"budget","op":"gte","value":"10"}]]';
 graph:=jsonb_build_object('stages',jsonb_build_array(
 jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),
 jsonb_build_object('id',work,'name','Work','is_initial',false,'is_terminal',false),
 jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(
 jsonb_build_object('from_stage_id',st,'to_stage_id',work,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'field_conditions',common,'field_condition_groups',groups),
 jsonb_build_object('from_stage_id',work,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'field_condition_groups','[[{"field_key":"secret","op":"eq","value":"PRIVATE_GROUP_OPERAND"}]]'::jsonb)),'fields',fields);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid group',jsonb_set(graph,'{transitions,0,field_condition_groups}','[[]]'));RAISE EXCEPTION 'Empty group accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid group',jsonb_set(graph,'{transitions,0,field_condition_groups}','null'));RAISE EXCEPTION 'Null groups accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid group',jsonb_set(graph,'{transitions,0,field_condition_groups}','[[{"field_key":"missing","op":"present"}]]'));RAISE EXCEPTION 'Missing field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Grouped predicate fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 BEGIN PERFORM private.crm_validate_field_condition_groups(ver,common,(SELECT jsonb_agg(groups->0) FROM generate_series(1,11)));RAISE EXCEPTION 'Group limit bypass';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM private.crm_validate_field_condition_groups(ver,(SELECT jsonb_agg(common->0) FROM generate_series(1,50)),groups);RAISE EXCEPTION 'Total condition limit bypass';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,graph#-'{transitions,0,field_condition_groups}');rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'from_stage_id'=st::text AND x->'field_conditions'=common AND x->'field_condition_groups'=groups) THEN RAISE EXCEPTION 'Omitted group lost';END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,jsonb_set(graph,'{transitions,0,field_condition_groups}','[]'));rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'from_stage_id'=st::text AND x->'field_conditions'=common AND x->'field_condition_groups'='[]') THEN RAISE EXCEPTION 'Explicit group clearing changed common rules';END IF;
 PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,graph);rev:=rev+1;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 BEGIN UPDATE private.crm_process_transitions SET field_condition_groups='[]' WHERE version_id=ver;RAISE EXCEPTION 'Published groups mutable';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'Grouped predicates board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(st)),jsonb_build_object('id',c2,'name','Work','stage_ids',jsonb_build_array(work)),jsonb_build_object('id',c3,'name','Done','stage_ids',jsonb_build_array(fin))),ARRAY[role_id]);
 board:=(v->>'id')::uuid;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Grouped predicate request','',ARRAY[]::uuid[],NULL,ver,'{"budget":"1","reviewed":false}')->>'id')::uuid;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,c1,0);
 IF v#>>'{choices,0,blocked_reason}' IS DISTINCT FROM 'fields' THEN RAISE EXCEPTION 'Incomplete AND branch accepted';END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,0,work,false);RAISE EXCEPTION 'Board group bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 BEGIN PERFORM public.local_crm_request_transition_checked_override('published-access-staff',q,0,work,false,'No bypass');RAISE EXCEPTION 'WIP group bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"budget":"2"}');
 PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,1,work,false);
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'fields' OR v::text LIKE '%PRIVATE_GROUP_OPERAND%' OR v::text LIKE '%Private group label%' OR v::text LIKE '%"secret"%' THEN RAISE EXCEPTION 'Hidden alternative disclosure';END IF;
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q,2,fin,false);RAISE EXCEPTION 'Hidden group bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 q2:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Second alternative request','',ARRAY[]::uuid[],NULL,ver,'{"budget":"10","reviewed":true}')->>'id')::uuid;
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q2,0,work,false);
 RESET ROLE;
 IF private.crm_field_condition_groups_ready(q,'[{"field_key":"budget","op":"gt","value":"10"}]',groups) THEN RAISE EXCEPTION 'Alternative bypassed common condition';END IF;
 IF NOT private.crm_field_condition_groups_ready(q,common,'[]') THEN RAISE EXCEPTION 'Legacy flat AND changed';END IF;
 IF private.crm_field_condition_groups_ready(q,common,'[[]]') THEN RAISE EXCEPTION 'Empty group became true';END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q AND stage_id=work AND revision=2) OR NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q2 AND stage_id=work AND revision=1) THEN RAISE EXCEPTION 'Group request state mismatch';END IF;
 IF has_function_privilege('authenticated','private.crm_field_condition_groups_ready(uuid,jsonb,jsonb)','EXECUTE') OR has_function_privilege('service_role','private.crm_validate_field_condition_groups(uuid,jsonb,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Group ACL';END IF;
END $test$;
SELECT 'E4.5b grouped conditions, mandatory common rules, validation, compatibility, privacy and canonical transition assertions passed' AS result;
