-- Isolated tests after transition rules and rule editor.
\ir workflow-draft-editor.candidate.sql
DO $test$
DECLARE rev bigint; process_id uuid; version_id uuid; v jsonb; before_graph jsonb;
 stages jsonb:='[
 {"id":"63000000-0000-4000-8000-000000000001","name":"Начало","is_initial":true,"is_terminal":false},
 {"id":"63000000-0000-4000-8000-000000000002","name":"Готово","is_initial":false,"is_terminal":true}
 ]'::jsonb;
 edges jsonb:='[
 {"from_stage_id":"63000000-0000-4000-8000-000000000001","to_stage_id":"63000000-0000-4000-8000-000000000002","require_description":true,"require_participant":false,"require_confirmation":true,"allowed_roles":["custom_a","custom_a"]}
 ]'::jsonb;
 graph jsonb;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 graph:=jsonb_build_object('stages',stages,'transitions',edges);
 -- 1: non-owner cannot create; 2: stale revision cannot create.
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-1',rev,null,null,'Denied',graph);
  RAISE EXCEPTION 'nonowner draft create'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev-1,null,null,'Denied',graph);
  RAISE EXCEPTION 'stale draft create'; EXCEPTION WHEN serialization_failure THEN NULL; END;
 -- 3: incomplete draft may be stored, but not published.
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,null,null,'Editor fixture',
  jsonb_build_object('stages',stages,'transitions','[]'::jsonb));
 process_id:=(v->>'process_id')::uuid; version_id:=(v->>'version_id')::uuid; rev:=rev+1;
 IF process_id IS NULL OR version_id IS NULL OR v->>'graph_valid' IS DISTINCT FROM 'false'
 OR v->>'configuration_revision' IS DISTINCT FROM rev::text
 THEN RAISE EXCEPTION 'incomplete draft result'; END IF;
 BEGIN
  PERFORM public.local_crm_publish_process('fixture-token-3',rev,version_id);
  RAISE EXCEPTION 'incomplete draft published'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 -- 4: full replace; 5: get returns the same graph and revision.
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,graph);
 rev:=rev+1;
 IF v->>'graph_valid' IS DISTINCT FROM 'true' OR v->>'configuration_revision' IS DISTINCT FROM rev::text
 OR v#>'{transitions,0,allowed_roles}' IS DISTINCT FROM '["custom_a"]'::jsonb
 OR v#>>'{transitions,0,require_confirmation}' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'full draft result'; END IF;
 before_graph:=v;
 IF public.local_crm_process_editor_get('fixture-token-3',version_id) IS DISTINCT FROM before_graph
 THEN RAISE EXCEPTION 'editor read mismatch'; END IF;
 -- 6–10: invalid input, strict typing, duplicate stages, invalid edge, role.
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,graph||'{"unknown":true}'::jsonb);
  RAISE EXCEPTION 'unknown payload key'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,jsonb_set(graph,'{stages,0,is_initial}','"true"'::jsonb));
  RAISE EXCEPTION 'coerced boolean'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,jsonb_set(graph,'{stages}',stages||jsonb_build_array(stages->0)));
  RAISE EXCEPTION 'duplicate stage'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,jsonb_set(graph,'{transitions,0,to_stage_id}','"63000000-0000-4000-8000-000000000099"'::jsonb));
  RAISE EXCEPTION 'unknown stage'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,jsonb_set(graph,'{transitions,0,allowed_roles}','["superuser"]'::jsonb));
  RAISE EXCEPTION 'protected role selected'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 -- 11: rollback preserves graph and revision; 12: owner-only read.
 IF public.local_crm_process_editor_get('fixture-token-3',version_id) IS DISTINCT FROM before_graph THEN RAISE EXCEPTION 'failed save altered draft'; END IF;
 BEGIN
  PERFORM public.local_crm_process_editor_get('fixture-token-1',version_id);
  RAISE EXCEPTION 'nonowner read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 -- 13: publish; 14: immutable after publication.
 PERFORM public.local_crm_publish_process('fixture-token-3',rev,version_id); rev:=rev+1;
 IF public.local_crm_process_editor_get('fixture-token-3',version_id)->>'published' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'not published'; END IF;
 BEGIN
  PERFORM public.local_crm_process_draft_save('fixture-token-3',rev,process_id,version_id,null,graph);
  RAISE EXCEPTION 'published draft replaced'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 -- 15: create next version with new stage identities.
 v:=public.local_crm_process_draft_save('fixture-token-3',rev,process_id,null,null,'{"stages":[],"transitions":[]}'::jsonb);
 rev:=rev+1;
 IF v->>'version_no' IS DISTINCT FROM '2' OR v->>'published' IS DISTINCT FROM 'false'
 OR v->>'graph_valid' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'next draft'; END IF;
 -- 16: audit includes snapshot and configuration revision.
 IF NOT EXISTS(SELECT 1 FROM private.e1_admin_audit WHERE revision=rev AND action='process.draft.save' AND current_value->>'version_no'='2')
 THEN RAISE EXCEPTION 'draft audit absent'; END IF;
 -- 17: ACL.
 IF has_function_privilege('anon','public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb)','EXECUTE')
 OR has_function_privilege('anon','public.local_crm_process_editor_get(text,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','public.local_crm_process_editor_get(text,uuid)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.local_crm_process_editor_get(text,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'draft editor ACL'; END IF;
END $test$;
SELECT 'draft snapshot editor assertions passed' AS result;

DO $test$
DECLARE v jsonb; next_page jsonb; rev bigint;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 v:=public.local_crm_process_editor_list('fixture-token-3',1,0);
 IF jsonb_array_length(v->'items') IS DISTINCT FROM 1 OR v->>'next_offset' IS DISTINCT FROM '1'
 OR v->>'configuration_revision' IS DISTINCT FROM rev::text THEN RAISE EXCEPTION 'list page'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v->'eligible_roles') x WHERE x->>'slug'='custom_a')
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(v->'eligible_roles') x WHERE x->>'slug' IN ('superuser','pending','legacy_role','inactive_role'))
 THEN RAISE EXCEPTION 'eligible role filter'; END IF;
 next_page:=public.local_crm_process_editor_list('fixture-token-3',1,1);
 IF next_page#>>'{items,0,version_id}' IS NOT DISTINCT FROM v#>>'{items,0,version_id}' THEN RAISE EXCEPTION 'duplicate page'; END IF;
 v:=public.local_crm_process_editor_list('fixture-token-3',1,1000000);
 IF v->'items' IS DISTINCT FROM '[]'::jsonb OR v->>'next_offset' IS NOT NULL
 OR v->>'configuration_revision' IS DISTINCT FROM rev::text THEN RAISE EXCEPTION 'empty page'; END IF;
 BEGIN
  PERFORM public.local_crm_process_editor_list('fixture-token-1',1,0);
  RAISE EXCEPTION 'nonowner list'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.local_crm_process_editor_list('fixture-token-3',101,0);
  RAISE EXCEPTION 'page limit'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF has_function_privilege('anon','public.local_crm_process_editor_list(text,integer,integer)','EXECUTE')
 OR has_function_privilege('authenticated','public.local_crm_process_editor_list(text,integer,integer)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.local_crm_process_editor_list(text,integer,integer)','EXECUTE')
 THEN RAISE EXCEPTION 'list ACL'; END IF;
END $test$;
SELECT 'editor list assertions passed' AS result;
