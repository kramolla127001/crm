-- Preview: duplicate a board-local template without assigning it or activating it.
-- Copy only currently mapped published versions and valid mapped rules. No other board access.
CREATE OR REPLACE FUNCTION public.local_crm_board_acl_template_copy(p_token text,p_expected_revision bigint,p_board uuid,p_source uuid,p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid; v_id uuid; v_revision bigint; v_name text:=btrim(p_name);
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_board IS NULL OR p_source IS NULL OR v_name IS NULL OR char_length(v_name) NOT BETWEEN 2 AND 80 THEN
  RAISE EXCEPTION 'Invalid template name or context' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM private.crm_boards WHERE id=p_board FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM private.crm_board_acl_profiles WHERE board_id=p_board AND id=p_source AND kind='template' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board template' USING ERRCODE='22023'; END IF;
 INSERT INTO private.crm_board_acl_profiles(board_id,kind,name,active)
 VALUES(p_board,'template',v_name,false) RETURNING id INTO v_id;
 INSERT INTO private.crm_board_acl_operations(board_id,profile_id,operation,scope,allowed)
 SELECT board_id,v_id,operation,scope,allowed FROM private.crm_board_acl_operations WHERE board_id=p_board AND profile_id=p_source;
 INSERT INTO private.crm_board_acl_configured_versions(board_id,profile_id,version_id)
 SELECT c.board_id,v_id,c.version_id FROM private.crm_board_acl_configured_versions c
 WHERE c.board_id=p_board AND c.profile_id=p_source AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,c.version_id));
 INSERT INTO private.crm_board_acl_stage_operations(board_id,profile_id,version_id,stage_id,operation,scope,allowed)
 SELECT o.board_id,v_id,o.version_id,o.stage_id,o.operation,o.scope,o.allowed FROM private.crm_board_acl_stage_operations o
 WHERE o.board_id=p_board AND o.profile_id=p_source
 AND EXISTS(SELECT 1 FROM private.crm_board_acl_configured_versions c WHERE c.board_id=p_board AND c.profile_id=v_id AND c.version_id=o.version_id)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,o.version_id) s WHERE s.stage_id=o.stage_id);
 INSERT INTO private.crm_board_acl_fields(board_id,profile_id,version_id,stage_id,field_key,access)
 SELECT f.board_id,v_id,f.version_id,f.stage_id,f.field_key,f.access FROM private.crm_board_acl_fields f
 WHERE f.board_id=p_board AND f.profile_id=p_source
 AND EXISTS(SELECT 1 FROM private.crm_board_acl_configured_versions c WHERE c.board_id=p_board AND c.profile_id=v_id AND c.version_id=f.version_id)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,f.version_id) s WHERE s.stage_id=f.stage_id);
 INSERT INTO private.crm_board_acl_transitions(board_id,profile_id,version_id,from_stage_id,to_stage_id,allowed)
 SELECT t.board_id,v_id,t.version_id,t.from_stage_id,t.to_stage_id,t.allowed FROM private.crm_board_acl_transitions t
 WHERE t.board_id=p_board AND t.profile_id=p_source
 AND EXISTS(SELECT 1 FROM private.crm_board_acl_configured_versions c WHERE c.board_id=p_board AND c.profile_id=v_id AND c.version_id=t.version_id)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,t.version_id) s WHERE s.stage_id=t.from_stage_id)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,t.version_id) s WHERE s.stage_id=t.to_stage_id);
 v_revision:=private.e1_admin_record(v_actor,'crm.board_acl.template.copy',p_board::text||':'||v_id::text,'{}'::jsonb,
 jsonb_build_object('source_id',p_source,'name',v_name,'active',false,'versions',(SELECT count(*) FROM private.crm_board_acl_configured_versions WHERE board_id=p_board AND profile_id=v_id)));
 RETURN jsonb_build_object('id',v_id,'configuration_revision',v_revision::text);
END;
$$;
REVOKE ALL ON FUNCTION public.local_crm_board_acl_template_copy(text,bigint,uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_board_acl_template_copy(text,bigint,uuid,uuid,text) TO service_role;
-- Show explicit version confirmation even if the personal matrix is empty.
CREATE OR REPLACE FUNCTION public.local_crm_board_acl_detail_get(p_token text, p_board uuid, p_profile uuid, p_version uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 'configured',EXISTS(SELECT 1 FROM private.crm_board_acl_configured_versions WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version),
 'inherited_configured',EXISTS(SELECT 1 FROM private.crm_board_acl_configured_versions WHERE board_id=p_board AND profile_id=v_template AND version_id=p_version),
 'rules',private.crm_acl_version_rules(p_board,p_profile,p_version),
 'inherited',private.crm_acl_version_rules(p_board,v_template,p_version));
END;
$function$;

REVOKE ALL ON FUNCTION public.local_crm_board_acl_detail_get(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_board_acl_detail_get(text,uuid,uuid,uuid) TO service_role;
