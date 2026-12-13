-- Preview: creation form options use the same selected-board restrictions as the write RPC.
-- Keep existing organization, active-account and graph constraints.
CREATE OR REPLACE FUNCTION private.crm_acl_board_creation_allowed(p_actor uuid,p_board uuid,p_process uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_boards b
 JOIN private.crm_board_stage_map m ON m.board_id=b.id
 JOIN private.crm_process_stages s ON s.id=m.stage_id AND s.is_initial
 JOIN private.crm_process_versions v ON v.id=s.version_id AND v.published_at IS NOT NULL
 JOIN private.e1_processes p ON p.id=v.process_id AND p.active
 WHERE b.id=p_board AND b.active AND p.id=p_process
 AND v.id=(SELECT id FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1))
 AND private.crm_acl_board_visible_for_user(p_board,p_actor)
 AND private.crm_acl_prospective_allowed(p_actor,'tasks.create',p_process,p_department,p_team,p_board);
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_initial_board_candidate(p_board uuid,p_user uuid,p_version uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_process_stages s
 WHERE s.version_id=p_version AND s.is_initial
 AND private.crm_acl_scope_allowed(p_board,p_user,'tasks.view_details',p_version,s.id,
 private.crm_acl_context_scopes(p_user,p_department,p_team,false,true)));
$$;
REVOKE ALL ON FUNCTION private.crm_acl_board_creation_allowed(uuid,uuid,uuid,uuid,uuid),private.crm_acl_initial_board_candidate(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',q.process_id,'process_name',q.process_name,
 'department_id',q.department_id,'department_name',q.department_name,'team_id',q.team_id,'team_name',q.team_name)
 ORDER BY q.process_name,q.process_id,q.department_id NULLS FIRST,q.team_id NULLS FIRST),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id process_id,p.name process_name,c.department_id,c.department_name,c.team_id,c.team_name
 FROM private.e1_processes p
 JOIN LATERAL (SELECT id FROM private.crm_process_versions WHERE process_id=p.id AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1) v ON true
 CROSS JOIN (
 SELECT null::uuid department_id,null::text department_name,null::uuid team_id,null::text team_name
 UNION ALL SELECT d.id,d.name,null::uuid,null::text FROM private.e1_departments d WHERE d.active
 UNION ALL SELECT d.id,d.name,t.id,t.name FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id WHERE t.active AND d.active
 ) c
 WHERE p.active AND private.crm_acl_board_creation_allowed(actor,p_board,p.id,c.department_id,c.team_id)
 AND private.crm_validate_process_graph(v.id)
 ORDER BY p.name,p.id,c.department_id NULLS FIRST,c.team_id NULLS FIRST LIMIT p_limit+1 OFFSET p_offset) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_request_create_field_options(p_token text, p_board uuid, p_process uuid, p_department uuid, p_team uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_acl_board_creation_allowed(actor,p_board,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_acl_prospective_allowed(actor,'tasks.view_details',p_process,p_department,p_team,p_board)
 AND private.crm_acl_prospective_allowed(actor,'requests.edit_fields',p_process,p_department,p_team,p_board);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_acl_prospective_field_access(actor,p_process,p_department,p_team,d.version_id,v_stage,d.field_key,p_board)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'help_text',d.help_text,'section',coalesce(d.create_section,d.detail_section),'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY coalesce(d.create_position,d.position),d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_acl_prospective_field_access(actor,p_process,p_department,p_team,d.version_id,v_stage,d.field_key,p_board)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=v_version),'create',items));
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_request_create_responsible_options(p_token text, p_board uuid, p_process uuid, p_department uuid, p_team uuid, p_limit integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; required boolean; v_version uuid; v_items jsonb:='[]'; v_next integer; v_can_assign boolean;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_acl_board_creation_allowed(v_actor,p_board,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Invalid options page' USING errcode='22023'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 SELECT responsible_required INTO required FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 IF NOT FOUND OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 v_can_assign:=private.crm_acl_prospective_allowed(v_actor,'tasks.view_details',p_process,p_department,p_team,p_board)
 AND private.crm_acl_prospective_allowed(v_actor,'tasks.assign',p_process,p_department,p_team,p_board);
 IF v_can_assign THEN
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name) ORDER BY x.full_name,x.id),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id,p.full_name FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system
 JOIN public.app_users u ON u.id=p.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now())
 WHERE p.active AND p.id<>v_actor AND p.role NOT IN ('superuser','pending')
 AND EXISTS(SELECT 1 FROM private.crm_primary_boards pb JOIN private.crm_process_stages s ON s.version_id=v_version AND s.is_initial
 WHERE pb.process_id=p_process AND private.crm_acl_scope_allowed(pb.board_id,p.id,'tasks.view_details',v_version,s.id,private.crm_acl_context_scopes(p.id,p_department,p_team,false,true)))
 AND private.crm_acl_initial_board_candidate(p_board,p.id,v_version,p_department,p_team)
 AND (p_team IS NOT NULL AND EXISTS(SELECT 1 FROM private.e1_team_members m WHERE m.team_id=p_team AND m.user_id=p.id AND m.active)
 OR p_team IS NULL AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_department_members m WHERE m.department_id=p_department AND m.user_id=p.id AND m.active)))
 ORDER BY p.full_name,p.id LIMIT p_limit+1 OFFSET p_offset) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 END IF;
 RETURN jsonb_build_object('responsible_required',required,'can_assign',v_can_assign,'can_override_wip',private.crm_acl_prospective_allowed(v_actor,'requests.wip_override',p_process,p_department,p_team,p_board),'items',v_items,'next_offset',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_request_create_configured(p_token text, p_board uuid, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_employees uuid[], p_wip_reason text, p_expected_version uuid, p_initial_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 -- Serialize with board/process configuration mutations using the existing lock order.
 perform 1 from private.e1_admin_state where singleton for share;
 if not found then raise exception 'Authorization not configured' using errcode='42501'; end if;
 if private.crm_lock_mutation_actor(p_token) is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 if not exists(
  select 1 from private.crm_boards b
  join private.crm_board_stage_map m on m.board_id=b.id
  join private.crm_process_stages s on s.id=m.stage_id and s.is_initial
  join private.crm_process_versions v on v.id=s.version_id
  join private.e1_processes p on p.id=v.process_id
  where b.id=p_board and b.active and p.id=p_process and p.active
   and v.id=p_expected_version and v.published_at is not null
   and v.id=(select id from private.crm_process_versions where process_id=p_process and published_at is not null order by version_no desc limit 1)
 ) then raise exception 'Board creation context changed' using errcode='55000'; end if;
 if not private.crm_acl_prospective_allowed(private.local_actor(p_token),'tasks.create',p_process,p_department,p_team,p_board)
 then raise exception 'Board creation denied' using errcode='42501'; end if;
 if cardinality(p_employees)>0 and (not private.crm_acl_prospective_allowed(private.local_actor(p_token),'tasks.view_details',p_process,p_department,p_team,p_board)
 or not private.crm_acl_prospective_allowed(private.local_actor(p_token),'tasks.assign',p_process,p_department,p_team,p_board))
 then raise exception 'Initial assignment denied' using errcode='42501'; end if;
 if p_wip_reason is not null and not private.crm_acl_prospective_allowed(private.local_actor(p_token),'requests.wip_override',p_process,p_department,p_team,p_board)
 then raise exception 'Capacity override denied' using errcode='42501'; end if;
 if jsonb_typeof(p_initial_values) is distinct from 'object' then raise exception 'Invalid initial fields' using errcode='22023'; end if;
 if exists(select 1 from jsonb_object_keys(p_initial_values) as k(key)
 join private.crm_process_stages s on s.version_id=p_expected_version and s.is_initial
 where private.crm_acl_prospective_field_access(private.local_actor(p_token),p_process,p_department,p_team,p_expected_version,s.id,k.key,p_board)<>'edit')
 then raise exception 'Field access denied' using errcode='42501'; end if;
 -- Validate candidate access on the selected board in the same transaction.
 if exists(select 1 from unnest(private.crm_normalize_responsibles(p_employees)) e(user_id)
 where not private.crm_acl_initial_board_candidate(p_board,e.user_id,p_expected_version,p_department,p_team))
 then raise exception 'Initial responsible unavailable on board' using errcode='42501'; end if;
 -- Preserve the existing payload digest and key across both creation entry points.
 return public.local_crm_request_create_configured(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_employees,p_wip_reason,p_expected_version,p_initial_values);
end;
$function$;

REVOKE ALL ON FUNCTION public.local_crm_board_request_create_options(text,uuid,integer,integer),public.local_crm_board_request_create_field_options(text,uuid,uuid,uuid,uuid),public.local_crm_board_request_create_responsible_options(text,uuid,uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_board_request_create_options(text,uuid,integer,integer),public.local_crm_board_request_create_field_options(text,uuid,uuid,uuid,uuid),public.local_crm_board_request_create_responsible_options(text,uuid,uuid,uuid,uuid,integer,integer) TO service_role;
