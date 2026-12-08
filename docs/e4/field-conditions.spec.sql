\ir field-conditions.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; hidden_role text; pr uuid; ver uuid;
 st uuid:=gen_random_uuid(); work uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid();
 q uuid; v jsonb; graph jsonb; fields jsonb; rules jsonb; d text;
 board uuid; c1 uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); c3 uuid:=gen_random_uuid();
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT slug INTO STRICT hidden_role FROM public.app_roles WHERE name='Custom field restricted fixture';
 SELECT jsonb_agg(jsonb_build_object('key',k,'label',k,'kind',kind,'options',opts,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id))) INTO fields
 FROM (VALUES ('budget','decimal','[]'::jsonb),('reviewed','boolean','[]'::jsonb),('deadline','date','[]'::jsonb),('reference','text','[]'::jsonb),('category','select','[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}]'::jsonb),('optional','text','[]'::jsonb)) f(k,kind,opts);
 fields:=fields||jsonb_build_array(jsonb_build_object('key','secret','label','Private predicate label','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(hidden_role),'edit_roles',jsonb_build_array(hidden_role)));
 rules:='[{"field_key":"budget","op":"between","value":"9007199254740993.125","upper":"9007199254740993.126"},{"field_key":"reviewed","op":"eq","value":false},{"field_key":"deadline","op":"gte","value":"2028-02-29"},{"field_key":"reference","op":"contains","value":"ABC"},{"field_key":"category","op":"in","value":["a","b"]},{"field_key":"optional","op":"absent"}]'::jsonb;
 graph:=jsonb_build_object('stages',jsonb_build_array(
  jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),
  jsonb_build_object('id',work,'name','Work','is_initial',false,'is_terminal',false),
  jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(
  jsonb_build_object('from_stage_id',st,'to_stage_id',work,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'field_conditions',rules),
  jsonb_build_object('from_stage_id',work,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id),'field_conditions','[{"field_key":"secret","op":"eq","value":"PRIVATE_THRESHOLD"}]'::jsonb)),'fields',fields);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid predicate',jsonb_set(graph,'{transitions,0,field_conditions,0,field_key}','"missing"'));RAISE EXCEPTION 'Unknown field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid predicate',jsonb_set(graph,'{transitions,0,field_conditions,0,value}','9007199254740993.125'));RAISE EXCEPTION 'Numeric JSON accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid predicate',jsonb_set(graph,'{transitions,0,field_conditions,0,upper}','"9007199254740993.124"'));RAISE EXCEPTION 'Inverted range accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid predicate',jsonb_set(graph,'{transitions,0,field_conditions,1,op}','"gt"'));RAISE EXCEPTION 'Boolean comparison accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid predicate',jsonb_set(graph,'{transitions,0,field_conditions,4,value}','["a","a"]'));RAISE EXCEPTION 'Duplicate list operand accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid predicate',jsonb_set(graph,'{transitions,0,field_conditions,2,value}','"2027-02-29"'));RAISE EXCEPTION 'Invalid date accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Typed predicate fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'from_stage_id'=st::text AND x->'field_conditions'=rules) THEN RAISE EXCEPTION 'Predicate snapshot missing';END IF;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,pr,ver,NULL,graph#-'{transitions,0,field_conditions}');rev:=rev+1;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'transitions') x WHERE x->>'from_stage_id'=st::text AND x->'field_conditions'=rules) THEN RAISE EXCEPTION 'Omitted predicates lost';END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 BEGIN UPDATE private.crm_process_transitions SET field_conditions='[]' WHERE version_id=ver;RAISE EXCEPTION 'Published predicate mutable';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 v:=public.local_crm_board_save('fixture-token-3',rev,NULL,'Typed predicates board',true,
 jsonb_build_array(jsonb_build_object('id',c1,'name','Start','stage_ids',jsonb_build_array(st)),jsonb_build_object('id',c2,'name','Work','stage_ids',jsonb_build_array(work)),jsonb_build_object('id',c3,'name','Done','stage_ids',jsonb_build_array(fin))),ARRAY[role_id]);
 board:=(v->>'id')::uuid;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_configured('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Predicate fixture request','',ARRAY[]::uuid[],NULL,ver,'{"budget":"9007199254740993.124","reviewed":false,"deadline":"2028-02-29","reference":"prefixABC","category":"a"}')->>'id')::uuid;
 v:=public.local_crm_board_move_options('published-access-staff',board,q,c1,0);
 IF v#>>'{choices,0,blocked_reason}' IS DISTINCT FROM 'fields' THEN RAISE EXCEPTION 'Board condition projection';END IF;
 BEGIN PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,0,work,false);RAISE EXCEPTION 'Board predicate bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 BEGIN PERFORM public.local_crm_request_transition_checked_override('published-access-staff',q,0,work,false,'No bypass');RAISE EXCEPTION 'WIP predicate bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"budget":"9007199254740993.125","reference":"prefixabc"}');
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'fields' THEN RAISE EXCEPTION 'Case-sensitive contains failed';END IF;
 PERFORM public.local_crm_request_fields_set('published-access-staff',q,1,'{"reference":"prefixABC","optional":"filled"}');
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'fields' THEN RAISE EXCEPTION 'Absent predicate failed';END IF;
 PERFORM public.local_crm_request_fields_set('published-access-staff',q,2,'{"optional":null}');
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'All conditions should pass';END IF;
 PERFORM public.local_crm_board_move('published-access-staff',board,q,c1,c2,3,work,false);
 v:=public.local_crm_request_detail('published-access-staff',q);
 IF v#>>'{transitions,0,blocked_reason}' IS DISTINCT FROM 'fields' OR v::text LIKE '%PRIVATE_THRESHOLD%' OR v::text LIKE '%Private predicate label%' OR v::text LIKE '%"secret"%' THEN RAISE EXCEPTION 'Hidden predicate disclosure';END IF;
 BEGIN PERFORM public.local_crm_request_transition_checked('published-access-staff',q,4,fin,false);RAISE EXCEPTION 'Hidden predicate bypass';EXCEPTION WHEN raise_exception THEN GET STACKED DIAGNOSTICS d=PG_EXCEPTION_DETAIL;IF d IS DISTINCT FROM 'CRM_REQUIRED_FIELDS' THEN RAISE;END IF;END;
 RESET ROLE;
 IF NOT EXISTS(SELECT 1 FROM private.crm_requests WHERE id=q AND stage_id=work AND revision=4) THEN RAISE EXCEPTION 'Denied transition mutated request';END IF;
 IF private.crm_field_conditions_ready(q,'[{"field_key":"optional","op":"neq","value":"x"}]') THEN RAISE EXCEPTION 'Missing value satisfied inequality';END IF;
 IF NOT private.crm_field_conditions_ready(q,'[{"field_key":"reviewed","op":"present"},{"field_key":"budget","op":"eq","value":"9007199254740993.125000"}]') THEN RAISE EXCEPTION 'False presence or numeric equality';END IF;
 IF has_function_privilege('authenticated','private.crm_field_conditions_ready(uuid,jsonb)','EXECUTE') OR has_function_privilege('service_role','private.crm_validate_field_conditions(uuid,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'Predicate ACL';END IF;
END $test$;
SELECT 'E4.5a typed predicates, exact values, AND, validation, hidden metadata and canonical transition assertions passed' AS result;
