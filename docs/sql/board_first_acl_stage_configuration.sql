-- Preview: version-scoped ACL configuration. Does not activate the request evaluator.
CREATE OR REPLACE FUNCTION private.crm_acl_mapped_stages(p_board uuid,p_version uuid)
RETURNS TABLE(stage_id uuid,stage_name text,stage_position integer)
LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT s.id,s.name,s.position FROM private.crm_board_stage_map m
 JOIN private.crm_process_stages s ON s.id=m.stage_id
 JOIN private.crm_process_versions v ON v.id=s.version_id AND v.published_at IS NOT NULL
 WHERE m.board_id=p_board AND v.id=p_version;
$$;
REVOKE ALL ON FUNCTION private.crm_acl_mapped_stages(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_acl_version_rules(p_board uuid,p_profile uuid,p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT jsonb_build_object(
 'stage_rules',coalesce((SELECT jsonb_agg(jsonb_build_object('stage_id',o.stage_id,'operation',o.operation,'scope',o.scope,'allowed',o.allowed) ORDER BY o.stage_id,o.operation,o.scope)
 FROM private.crm_board_acl_stage_operations o WHERE o.board_id=p_board AND o.profile_id=p_profile AND o.version_id=p_version),'[]'::jsonb),
 'fields',coalesce((SELECT jsonb_agg(jsonb_build_object('stage_id',f.stage_id,'field_key',f.field_key,'access',f.access) ORDER BY f.stage_id,f.field_key)
 FROM private.crm_board_acl_fields f WHERE f.board_id=p_board AND f.profile_id=p_profile AND f.version_id=p_version),'[]'::jsonb),
 'transitions',coalesce((SELECT jsonb_agg(jsonb_build_object('from_stage_id',t.from_stage_id,'to_stage_id',t.to_stage_id,'allowed',t.allowed) ORDER BY t.from_stage_id,t.to_stage_id)
 FROM private.crm_board_acl_transitions t WHERE t.board_id=p_board AND t.profile_id=p_profile AND t.version_id=p_version),'[]'::jsonb));
$$;
REVOKE ALL ON FUNCTION private.crm_acl_version_rules(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_board_acl_detail_get(p_token text,p_board uuid,p_profile uuid,p_version uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_revision bigint; v_template uuid;
BEGIN
 SELECT revision INTO STRICT v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 SELECT CASE WHEN t.active THEN t.id ELSE NULL END INTO v_template
 FROM private.crm_board_acl_profiles p LEFT JOIN private.crm_board_acl_profiles t ON t.board_id=p.board_id AND t.id=p.template_id
 WHERE p.board_id=p_board AND p.id=p_profile;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board ACL profile' USING ERRCODE='22023'; END IF;
 IF p_version IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version)) THEN
  RAISE EXCEPTION 'Version is not mapped to board' USING ERRCODE='22023'; END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'versions',coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'name',p.name,'version_no',v.version_no) ORDER BY p.name,v.version_no DESC,v.id)
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.published_at IS NOT NULL AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,v.id))),'[]'::jsonb),
 'stages',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.stage_id,'name',s.stage_name) ORDER BY s.stage_position,s.stage_id) FROM private.crm_acl_mapped_stages(p_board,p_version) s),'[]'::jsonb),
 'field_definitions',coalesce((SELECT jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label) ORDER BY f.position,f.field_key)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version),'[]'::jsonb),
 'edges',coalesce((SELECT jsonb_agg(jsonb_build_object('from_stage_id',t.from_stage_id,'to_stage_id',t.to_stage_id,'from_name',a.stage_name,'to_name',b.stage_name) ORDER BY a.stage_position,b.stage_position)
 FROM private.crm_process_transitions t JOIN private.crm_acl_mapped_stages(p_board,p_version) a ON a.stage_id=t.from_stage_id
 JOIN private.crm_acl_mapped_stages(p_board,p_version) b ON b.stage_id=t.to_stage_id WHERE t.version_id=p_version),'[]'::jsonb),
 'rules',private.crm_acl_version_rules(p_board,p_profile,p_version),
 'inherited',private.crm_acl_version_rules(p_board,v_template,p_version));
END;
$$;
CREATE OR REPLACE FUNCTION public.local_crm_board_acl_detail_save(p_token text,p_expected_revision bigint,p_board uuid,p_profile uuid,p_version uuid,p_stage_rules jsonb,p_fields jsonb,p_transitions jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid; v_previous jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 PERFORM 1 FROM private.crm_boards WHERE id=p_board FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM private.crm_board_acl_profiles WHERE board_id=p_board AND id=p_profile FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version)) THEN RAISE EXCEPTION 'Unknown profile or unmapped version' USING ERRCODE='22023'; END IF;
 IF p_stage_rules IS NULL OR p_fields IS NULL OR p_transitions IS NULL OR jsonb_typeof(p_stage_rules)<>'array' OR jsonb_typeof(p_fields)<>'array' OR jsonb_typeof(p_transitions)<>'array'
 THEN RAISE EXCEPTION 'Invalid ACL arrays' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_stage_rules)>10000 OR jsonb_array_length(p_fields)>10000 OR jsonb_array_length(p_transitions)>4000
 THEN RAISE EXCEPTION 'ACL size limit' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_stage_rules) x WHERE jsonb_typeof(x)<>'object'
 OR NOT(x ?& ARRAY['stage_id','operation','scope','allowed']) OR jsonb_typeof(x->'stage_id')<>'string' OR jsonb_typeof(x->'operation')<>'string' OR jsonb_typeof(x->'scope')<>'string' OR jsonb_typeof(x->'allowed')<>'boolean'
 OR NOT((x->>'operation')=ANY(private.crm_board_acl_operation_keys())) OR x->>'operation' IN ('board.view','tasks.create')
 OR x->>'scope' NOT IN ('all','created','assigned','team','department')
 OR NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id::text=x->>'stage_id'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_stage_rules) x GROUP BY x->>'stage_id',x->>'operation',x->>'scope' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid stage operation' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_fields) x WHERE jsonb_typeof(x)<>'object'
 OR NOT(x ?& ARRAY['stage_id','field_key','access']) OR jsonb_typeof(x->'stage_id')<>'string' OR jsonb_typeof(x->'field_key')<>'string' OR jsonb_typeof(x->'access')<>'string'
 OR x->>'access' NOT IN ('hidden','read','edit')
 OR NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id::text=x->>'stage_id')
 OR NOT EXISTS(SELECT 1 FROM private.crm_field_definitions f WHERE f.version_id=p_version AND f.field_key=x->>'field_key'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_fields) x GROUP BY x->>'stage_id',x->>'field_key' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid field rule' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_transitions) x WHERE jsonb_typeof(x)<>'object'
 OR NOT(x ?& ARRAY['from_stage_id','to_stage_id','allowed']) OR jsonb_typeof(x->'from_stage_id')<>'string' OR jsonb_typeof(x->'to_stage_id')<>'string' OR jsonb_typeof(x->'allowed')<>'boolean'
 OR NOT EXISTS(SELECT 1 FROM private.crm_process_transitions t JOIN private.crm_acl_mapped_stages(p_board,p_version) a ON a.stage_id=t.from_stage_id JOIN private.crm_acl_mapped_stages(p_board,p_version) b ON b.stage_id=t.to_stage_id WHERE t.version_id=p_version AND t.from_stage_id::text=x->>'from_stage_id' AND t.to_stage_id::text=x->>'to_stage_id'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_transitions) x GROUP BY x->>'from_stage_id',x->>'to_stage_id' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid transition rule' USING ERRCODE='22023'; END IF;
 v_previous:=private.crm_acl_version_rules(p_board,p_profile,p_version);
 DELETE FROM private.crm_board_acl_stage_operations WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version;
 DELETE FROM private.crm_board_acl_fields WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version;
 DELETE FROM private.crm_board_acl_transitions WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version;
 INSERT INTO private.crm_board_acl_stage_operations(board_id,profile_id,version_id,stage_id,operation,scope,allowed)
 SELECT p_board,p_profile,p_version,(x->>'stage_id')::uuid,x->>'operation',x->>'scope',(x->>'allowed')::boolean FROM jsonb_array_elements(p_stage_rules) x;
 INSERT INTO private.crm_board_acl_fields(board_id,profile_id,version_id,stage_id,field_key,access)
 SELECT p_board,p_profile,p_version,(x->>'stage_id')::uuid,x->>'field_key',x->>'access' FROM jsonb_array_elements(p_fields) x;
 INSERT INTO private.crm_board_acl_transitions(board_id,profile_id,version_id,from_stage_id,to_stage_id,allowed)
 SELECT p_board,p_profile,p_version,(x->>'from_stage_id')::uuid,(x->>'to_stage_id')::uuid,(x->>'allowed')::boolean FROM jsonb_array_elements(p_transitions) x;
 v_revision:=private.e1_admin_record(v_actor,'crm.board_acl.version.save',p_board::text||':'||p_profile::text||':'||p_version::text,v_previous,private.crm_acl_version_rules(p_board,p_profile,p_version));
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$$;
REVOKE ALL ON FUNCTION public.local_crm_board_acl_detail_get(text,uuid,uuid,uuid),public.local_crm_board_acl_detail_save(text,bigint,uuid,uuid,uuid,jsonb,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_board_acl_detail_get(text,uuid,uuid,uuid),public.local_crm_board_acl_detail_save(text,bigint,uuid,uuid,uuid,jsonb,jsonb,jsonb) TO service_role;
