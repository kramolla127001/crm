-- Board-authoritative creation and display projection. Preserve legacy response fields during coordinated rollout.
CREATE OR REPLACE FUNCTION private.crm_acl_prospective_allowed(p_user uuid, p_key text, p_process uuid, p_department uuid, p_team uuid, p_board uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM private.e1_processes p
 JOIN LATERAL (SELECT id FROM private.crm_process_versions WHERE process_id=p.id AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1) v ON true
 JOIN private.crm_process_stages s ON s.version_id=v.id AND s.is_initial
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=p.id
 CROSS JOIN LATERAL (SELECT private.crm_acl_context_scopes(p_user,p_department,p_team,
 p_key<>'tasks.create' OR (p_department IS NULL AND p_team IS NULL),false) AS scopes) c
 WHERE p.id=p_process AND p.active AND pb.board_id IS NOT NULL
 AND EXISTS(SELECT 1 FROM private.crm_boards b JOIN private.crm_board_stage_map m ON m.board_id=b.id AND m.stage_id=s.id JOIN private.crm_board_columns c2 ON c2.board_id=m.board_id AND c2.id=m.column_id AND c2.archived_at IS NULL WHERE b.id=pb.board_id AND b.active)
 AND (p_board IS NULL OR p_board=pb.board_id) AND p_key=ANY(private.crm_board_acl_operation_keys()) AND p_key<>'board.view'
 AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_departments d WHERE d.id=p_department AND d.active))
 AND (p_team IS NULL OR EXISTS(SELECT 1 FROM private.e1_teams t WHERE t.id=p_team AND t.department_id=p_department AND t.active))
 AND (private.crm_acl_owner(p_user) OR (pb.board_id IS NOT NULL
 AND private.crm_acl_scope_allowed(pb.board_id,p_user,p_key,v.id,s.id,c.scopes)
 AND (p_board IS NULL OR p_board=pb.board_id OR private.crm_acl_scope_allowed(p_board,p_user,p_key,v.id,s.id,c.scopes)))));
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_options(p_token text, p_limit integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next integer;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid options page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('board_id',q.board_id,'process_id',q.process_id,'process_name',q.process_name,
 'department_id',q.department_id,'department_name',q.department_name,'team_id',q.team_id,'team_name',q.team_name,'version_id',q.version_id)
 ORDER BY q.process_name,q.process_id,q.department_id NULLS FIRST,q.team_id NULLS FIRST),'[]'::jsonb) INTO v_items
 FROM (SELECT pb.board_id,p.id process_id,b.name process_name,c.department_id,c.department_name,c.team_id,c.team_name,v.id version_id
 FROM private.e1_processes p JOIN private.crm_primary_boards pb ON pb.process_id=p.id JOIN private.crm_boards b ON b.id=pb.board_id AND b.active
 JOIN LATERAL (SELECT id FROM private.crm_process_versions WHERE process_id=p.id AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1) v ON true
 CROSS JOIN (
 SELECT null::uuid department_id,null::text department_name,null::uuid team_id,null::text team_name
 UNION ALL SELECT d.id,d.name,null::uuid,null::text FROM private.e1_departments d WHERE d.active
 UNION ALL SELECT d.id,d.name,t.id,t.name FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id WHERE t.active AND d.active
 ) c
 WHERE p.active AND private.crm_may_create_request(p_token,p.id,c.department_id,c.team_id)
 AND private.crm_validate_process_graph(v.id)
 ORDER BY p.name,p.id,c.department_id NULLS FIRST,c.team_id NULLS FIRST LIMIT p_limit+1 OFFSET p_offset) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton));
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_request_create_options(p_token text, p_board uuid, p_limit integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next integer; actor uuid;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards b WHERE b.id=p_board AND b.active) OR NOT private.crm_acl_board_visible_for_user(p_board,actor) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid options page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('board_id',q.board_id,'process_id',q.process_id,'process_name',q.process_name,
 'department_id',q.department_id,'department_name',q.department_name,'team_id',q.team_id,'team_name',q.team_name,'version_id',q.version_id)
 ORDER BY q.process_name,q.process_id,q.department_id NULLS FIRST,q.team_id NULLS FIRST),'[]'::jsonb) INTO v_items
 FROM (SELECT pb.board_id,p.id process_id,b.name process_name,c.department_id,c.department_name,c.team_id,c.team_name,v.id version_id
 FROM private.e1_processes p JOIN private.crm_primary_boards pb ON pb.process_id=p.id JOIN private.crm_boards b ON b.id=pb.board_id AND b.active
 JOIN LATERAL (SELECT id FROM private.crm_process_versions WHERE process_id=p.id AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1) v ON true
 CROSS JOIN (
 SELECT null::uuid department_id,null::text department_name,null::uuid team_id,null::text team_name
 UNION ALL SELECT d.id,d.name,null::uuid,null::text FROM private.e1_departments d WHERE d.active
 UNION ALL SELECT d.id,d.name,t.id,t.name FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id WHERE t.active AND d.active
 ) c
 WHERE p.active AND pb.board_id=p_board AND private.crm_acl_board_creation_allowed(actor,p_board,p.id,c.department_id,c.team_id)
 AND private.crm_validate_process_graph(v.id)
 ORDER BY p.name,p.id,c.department_id NULLS FIRST,c.team_id NULLS FIRST LIMIT p_limit+1 OFFSET p_offset) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton));
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_list(p_token text, p_limit integer, p_before bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid request page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,
 'board_id',q.board_id,'process_id',q.process_id,'process_name',q.process_name,'stage_id',q.stage_id,'stage_name',q.stage_name,
 'revision',q.revision::text,'terminal',q.terminal) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,pb.board_id,coalesce(b.name,p.name) process_name,r.stage_id,private.crm_stage_label(s.id) stage_name,r.revision,s.is_terminal terminal
 FROM private.crm_requests r JOIN private.e1_processes p ON p.id=r.process_id
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=p.id LEFT JOIN private.crm_boards b ON b.id=pb.board_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE (p_before IS NULL OR r.number<p_before)
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN
  v_items:=v_items-p_limit; v_next:=v_items->(p_limit-1)->>'number';
 END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_detail(p_token text, p_request uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_result jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'description',q.description,
 'priority',q.priority,'board_id',pb.board_id,'process_id',q.process_id,'process_name',coalesce(b.name,p.name),'stage_id',q.stage_id,'stage_name',private.crm_stage_label(s.id),
 'version_id',q.version_id,'revision',q.revision::text,'terminal',s.is_terminal,
 'responsible_required',s.responsible_required,
 'stage_responsible_ids',private.crm_responsible_ids(q.id),
 'stage_responsibles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',z.user_id,'name',rp.full_name,'needs_review',NOT private.crm_acl_responsible_in_context(q.id,z.user_id,q.stage_id,NULL::uuid)) ORDER BY rp.full_name,z.user_id) FROM private.crm_request_responsibles z JOIN public.profiles rp ON rp.id=z.user_id WHERE z.request_id=q.id),'[]'::jsonb),
 'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),
 'can_view_history',private.crm_has_request_permission(p_token,'history.view',q.id),
 'can_view_participants',private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_view_wip_audit',private.crm_has_request_permission(p_token,'requests.wip_audit_view',q.id),
 'can_override_wip',private.crm_has_request_permission(p_token,'requests.wip_override',q.id),
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',private.crm_stage_label(dest.id),'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none' AND private.crm_acl_request_edge_allowed(v_actor,q.id,e.to_stage_id)),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',private.crm_stage_label(dest.id),'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) OR NOT private.crm_field_condition_groups_ready(q.id,e.field_conditions,e.field_condition_groups) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END)||private.crm_transition_client_access(v_actor,q.id,dest.id,NULL::uuid) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND private.crm_acl_request_transition_allowed(v_actor,q.id,e.to_stage_id)),'[]'::jsonb) ELSE '[]'::jsonb END)
 INTO v_result FROM private.crm_requests q JOIN private.e1_processes p ON p.id=q.process_id
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=p.id LEFT JOIN private.crm_boards b ON b.id=pb.board_id
 JOIN private.crm_process_versions v ON v.id=q.version_id
 JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$function$;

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
 'versions',coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'name',p.name,'version_no',v.version_no,'current',v.id=(select v2.id from private.crm_process_versions v2 where v2.process_id=v.process_id and v2.published_at is not null order by v2.version_no desc limit 1),'effective_from',v.published_at) ORDER BY p.name,v.version_no DESC,v.id)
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
