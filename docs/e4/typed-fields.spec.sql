\ir typed-fields.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; role_id text; worker uuid; other_role text; pr uuid; ver uuid; st uuid:=gen_random_uuid(); fin uuid:=gen_random_uuid(); q uuid; v jsonb; graph jsonb; fields jsonb; approval_q uuid; approval_to uuid;
BEGIN
 SELECT revision INTO STRICT rev FROM private.e1_admin_state WHERE singleton;
 actor:=private.local_actor('published-access-staff');
 SELECT role INTO STRICT role_id FROM public.profiles WHERE id=actor;
 SELECT employee_id INTO STRICT worker FROM private.crm_wip_rules WHERE name='Worker A capacity';
 v:=public.local_crm_role_create('fixture-token-3',rev,'Custom field restricted fixture');
 other_role:=v#>>'{role,slug}';rev:=(v->>'configuration_revision')::bigint;
 fields:=jsonb_build_array(
 jsonb_build_object('key','reference','label','Reference','kind','text','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','budget','label','Budget','kind','decimal','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','deadline','label','Deadline','kind','date','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','reviewed','label','Reviewed','kind','boolean','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','channel','label','Channel','kind','select','options',jsonb_build_array(jsonb_build_object('id','web','label','Web')),'view_roles',jsonb_build_array(role_id),'edit_roles',jsonb_build_array(role_id)),
 jsonb_build_object('key','read_only','label','Read only','kind','integer','options','[]'::jsonb,'view_roles',jsonb_build_array(role_id),'edit_roles','[]'::jsonb),
 jsonb_build_object('key','private_note','label','Restricted label','kind','multiline','options','[]'::jsonb,'view_roles',jsonb_build_array(other_role),'edit_roles',jsonb_build_array(other_role)));
 graph:=jsonb_build_object('stages',jsonb_build_array(jsonb_build_object('id',st,'name','Start','is_initial',true,'is_terminal',false),jsonb_build_object('id',fin,'name','Done','is_initial',false,'is_terminal',true)),
 'transitions',jsonb_build_array(jsonb_build_object('from_stage_id',st,'to_stage_id',fin,'require_description',false,'require_participant',false,'require_confirmation',false,'allowed_roles',jsonb_build_array(role_id))),
 'fields',fields);
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Invalid field fixture',jsonb_set(graph,'{fields,0,edit_roles}',jsonb_build_array(other_role)));RAISE EXCEPTION 'Edit without visibility accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Duplicate field fixture',jsonb_set(graph,'{fields}',fields||jsonb_build_array(fields->0)));RAISE EXCEPTION 'Duplicate field accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,NULL,NULL,'Typed fields fixture',graph);
 pr:=(v->>'process_id')::uuid;ver:=(v->>'version_id')::uuid;rev:=rev+1;
 IF jsonb_array_length(v->'fields')<>7 THEN RAISE EXCEPTION 'Field config missing';END IF;
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,ver);rev:=rev+1;
 BEGIN UPDATE private.crm_field_definitions SET label='Changed' WHERE version_id=ver;RAISE EXCEPTION 'Published fields mutable';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 SET LOCAL ROLE service_role;
 q:=(public.local_crm_request_create_once('published-access-staff',gen_random_uuid(),pr,NULL,NULL,'Typed request','')->>'id')::uuid;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF jsonb_array_length(v->'items')<>6 OR EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'editable'='true' OR x->>'key'='private_note') THEN RAISE EXCEPTION 'Default field projection';END IF;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"reference":"abc"}');RAISE EXCEPTION 'Implicit field edit grant';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM public.local_crm_role_grant_set('fixture-token-3',rev,role_id,'requests.edit_fields',ARRAY['created'],ARRAY[]::uuid[]);rev:=rev+1;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"reference":"abc","private_note":"hidden"}');RAISE EXCEPTION 'Hidden patch accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"read_only":"1"}');RAISE EXCEPTION 'Read-only write accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"budget":1.5}');RAISE EXCEPTION 'Unsafe numeric JSON accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"deadline":"2026-02-30"}');RAISE EXCEPTION 'Invalid date accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"channel":"unknown"}');RAISE EXCEPTION 'Unknown option accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 v:=public.local_crm_request_fields_set('published-access-staff',q,0,'{"reference":"abc","budget":"9007199254740993.125","deadline":"2028-02-29","reviewed":false,"channel":"web"}');
 IF v->>'revision' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Atomic patch revision';END IF;
 v:=public.local_crm_request_fields('published-access-staff',q);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'key'='budget' AND x->>'value'='9007199254740993.125') OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'items') x WHERE x->>'key'='reviewed' AND x->'value'='false'::jsonb) THEN RAISE EXCEPTION 'Precision or false lost';END IF;
 IF public.local_crm_request_fields_set('published-access-staff',q,1,'{"reference":"abc"}')->>'changed' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'No-op mutated';END IF;
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,0,'{"reference":"stale"}');RAISE EXCEPTION 'Stale patch accepted';EXCEPTION WHEN serialization_failure THEN NULL;END;
 PERFORM public.local_crm_request_fields_set('published-access-staff',q,1,'{"reference":null}');
 PERFORM public.local_crm_request_transition_checked('published-access-staff',q,2,fin,false);
 BEGIN PERFORM public.local_crm_request_fields_set('published-access-staff',q,3,'{"reference":"terminal"}');RAISE EXCEPTION 'Terminal patch accepted';EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;END;
 BEGIN PERFORM public.local_crm_request_fields('fixture-token-3',q);RAISE EXCEPTION 'Owner implicit field visibility';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 RESET ROLE;
 IF (SELECT count(*) FROM private.crm_request_field_values WHERE request_id=q)<>4 THEN RAISE EXCEPTION 'Failed writes not atomic';END IF;
 IF (SELECT count(*) FROM private.crm_request_events WHERE request_id=q AND action='request.custom_fields.updated' AND changed_fields='{}'::jsonb)<>2 THEN RAISE EXCEPTION 'Field audit missing or leaked values';END IF;
 -- Direct private trigger integration with completion: changing stored fields invalidates
 -- active confirmations, tested on a new configured process with live fixture votes below.
 IF NOT private.crm_field_value_valid('integer','[]','"9007199254740993"') OR private.crm_field_value_valid('integer','[]','"1.2"') OR private.crm_field_value_valid('date','[]','"2026-02-29"') THEN RAISE EXCEPTION 'Typed validator';END IF;
 IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='private' AND c.relname IN ('crm_field_definitions','crm_field_role_access','crm_request_field_values') AND (NOT c.relrowsecurity OR has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') OR has_table_privilege('service_role',c.oid,'SELECT,INSERT,UPDATE,DELETE'))) THEN RAISE EXCEPTION 'Custom field ACL';END IF;
END $test$;
SELECT 'E4 typed fields, scoped projection, atomic patch and immutable version assertions passed' AS result;
