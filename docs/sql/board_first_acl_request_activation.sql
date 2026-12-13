-- Preview: activate personal board ACL on request read/write and analytics paths.
-- This migration replaces predicates and their field/edge/board callers in one transaction.
-- Existing workflow rules, mutation lock order, revision checks and owner identity are preserved.
CREATE OR REPLACE FUNCTION private.crm_has_request_permission_for_user(p_user uuid,p_key text,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT CASE WHEN p_key='analytics.canonical_view' THEN private.crm_global_allowed(p_user,p_key)
 AND private.crm_acl_request_allowed(p_user,'tasks.view_details',p_request)
 ELSE private.crm_acl_request_allowed(p_user,p_key,p_request) END;
$$;
CREATE OR REPLACE FUNCTION private.crm_board_visible(p_token text,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_acl_board_visible_for_user(p_board,private.local_actor(p_token));
$$;
CREATE OR REPLACE FUNCTION private.crm_may_create_request(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_acl_prospective_allowed(private.local_actor(p_token),'tasks.create',p_process,p_department,p_team);
$$;
CREATE OR REPLACE FUNCTION private.crm_has_prospective_request_permission(p_token text,p_key text,p_process uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_acl_prospective_allowed(private.local_actor(p_token),p_key,p_process,p_department,p_team);
$$;

-- An approval requires the approval operation and the named edge, not the move operation.
CREATE OR REPLACE FUNCTION private.crm_acl_request_edge_allowed(p_user uuid,p_request uuid,p_to uuid,p_board uuid DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q JOIN private.crm_process_transitions t ON t.version_id=q.version_id AND t.from_stage_id=q.stage_id AND t.to_stage_id=p_to
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
 WHERE q.id=p_request AND (private.crm_acl_owner(p_user) OR
 (private.crm_acl_request_allowed(p_user,'tasks.view_details',q.id,p_board)
 AND private.crm_acl_edge_allowed_on_board(p_user,pb.board_id,q.version_id,q.stage_id,p_to)
 AND (p_board IS NULL OR p_board=pb.board_id OR private.crm_acl_edge_allowed_on_board(p_user,p_board,q.version_id,q.stage_id,p_to)))));
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_prospective_field_access(p_user uuid,p_process uuid,p_department uuid,p_team uuid,p_version uuid,p_stage uuid,p_key text,p_board uuid DEFAULT NULL)
RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce((SELECT CASE WHEN private.crm_acl_owner(p_user) THEN 'edit'
 WHEN private.crm_acl_prospective_allowed(p_user,'tasks.view_details',p_process,p_department,p_team,p_board)
 AND private.crm_acl_prospective_allowed(p_user,'requests.edit_fields',p_process,p_department,p_team,p_board)
 AND private.crm_acl_field_mode_on_board(p_user,pb.board_id,p_version,p_stage,p_key)='edit'
 AND (p_board IS NULL OR p_board=pb.board_id OR private.crm_acl_field_mode_on_board(p_user,p_board,p_version,p_stage,p_key)='edit')
 THEN 'edit' ELSE 'hidden' END
 FROM private.crm_process_versions v JOIN private.crm_process_stages s ON s.version_id=v.id AND s.id=p_stage AND s.is_initial
 JOIN private.crm_field_definitions f ON f.version_id=v.id AND f.field_key=p_key
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=v.process_id
 WHERE v.id=p_version AND v.process_id=p_process AND v.published_at IS NOT NULL),'hidden');
$$;
-- Evaluate a target stage using the persisted organization and participant context.
CREATE OR REPLACE FUNCTION private.crm_acl_at_stage(p_user uuid,p_request uuid,p_board uuid,p_stage uuid,p_key text,p_as_assigned boolean DEFAULT false)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q
 WHERE q.id=p_request AND private.crm_acl_scope_allowed(p_board,p_user,p_key,q.version_id,p_stage,
 private.crm_acl_context_scopes(p_user,q.department_id,q.team_id,q.created_by=p_user,
 p_as_assigned OR EXISTS(SELECT 1 FROM private.crm_request_participants x WHERE x.request_id=q.id AND x.user_id=p_user))));
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_participant_on_primary(p_request uuid,p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q JOIN private.crm_primary_boards b ON b.process_id=q.process_id
 WHERE q.id=p_request AND private.crm_acl_board_visible_for_user(b.board_id,p_user)
 AND private.crm_acl_version_configured(b.board_id,p_user,q.version_id));
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_candidate_stage(p_request uuid,p_user uuid,p_stage uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q JOIN private.crm_primary_boards b ON b.process_id=q.process_id
 WHERE q.id=p_request AND private.crm_acl_at_stage(p_user,q.id,b.board_id,p_stage,'tasks.view_details',true));
$$;
REVOKE ALL ON FUNCTION private.crm_acl_request_edge_allowed(uuid,uuid,uuid,uuid),
 private.crm_acl_prospective_field_access(uuid,uuid,uuid,uuid,uuid,uuid,text,uuid),
 private.crm_acl_at_stage(uuid,uuid,uuid,uuid,text,boolean),
 private.crm_acl_participant_on_primary(uuid,uuid),private.crm_acl_candidate_stage(uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[]; v_completion jsonb;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 SELECT e.* INTO v_edge FROM private.crm_process_transitions e
 JOIN private.crm_process_versions v ON v.id=e.version_id
 JOIN private.crm_process_stages s ON s.id=e.from_stage_id AND s.version_id=e.version_id
 WHERE e.version_id=v_request.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal
 AND e.from_stage_id=v_request.stage_id AND e.to_stage_id=p_to_stage;
 IF NOT FOUND THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 IF NOT private.crm_acl_request_transition_allowed(v_actor,p_request,p_to_stage)
 THEN RAISE EXCEPTION 'Transition access denied' USING errcode='42501'; END IF;
 IF v_edge.require_description AND btrim(v_request.description)='' THEN
  RAISE EXCEPTION 'Description required' USING errcode='22023';
 END IF;
 IF v_edge.require_participant AND NOT EXISTS(
 SELECT 1 FROM private.crm_request_participants x JOIN public.profiles p ON p.id=x.user_id
 JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN public.app_users u ON u.id=p.id
 WHERE x.request_id=p_request AND p.active AND NOT u.locked_permanently
 AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN RAISE EXCEPTION 'Active participant required' USING errcode='22023'; END IF;
 IF v_edge.require_confirmation AND p_confirmed IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'Confirmation required' USING errcode='22023';
 END IF;
 IF NOT private.crm_required_fields_ready(p_request,v_edge.required_field_keys) THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 IF NOT private.crm_field_condition_groups_ready(p_request,v_edge.field_conditions,v_edge.field_condition_groups) THEN RAISE EXCEPTION 'Field conditions not satisfied' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 v_completion:=private.crm_completion_guard(p_request,p_to_stage,v_actor);
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 IF v_old IS DISTINCT FROM v_new AND EXISTS(SELECT 1 FROM private.crm_process_stages WHERE id=p_to_stage AND NOT is_terminal)
 AND NOT private.crm_has_request_permission(p_token,'tasks.assign',p_request) THEN
  RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new,'completion_mode',v_completion->'mode','completion_confirmed',v_completion->'confirmed','completion_required',v_completion->'required'));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_board_handoff_many(p_token text, p_board uuid, p_request uuid, p_source uuid, p_target uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_request private.crm_requests%ROWTYPE;
BEGIN
 -- Same lock order as canonical transition and admin configuration.
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 IF private.crm_lock_mutation_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board)
 OR NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_acl_request_transition_allowed(private.local_actor(p_token),p_request,p_to_stage,p_board)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND column_id=p_source AND stage_id=v_request.stage_id)
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map m JOIN private.crm_process_stages s ON s.id=m.stage_id
 WHERE m.board_id=p_board AND m.column_id=p_target AND m.stage_id=p_to_stage AND s.version_id=v_request.version_id)
 THEN RAISE EXCEPTION 'Board or request changed' USING errcode='40001'; END IF;
 IF (cardinality(p_next_responsibles)>0 OR (private.crm_responsible_ids(p_request) IS DISTINCT FROM private.crm_normalize_responsibles(p_next_responsibles)
 AND EXISTS(SELECT 1 FROM private.crm_process_stages WHERE id=p_to_stage AND NOT is_terminal)))
 AND NOT private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.assign',p_request,p_board)
 THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
 IF p_wip_reason IS NOT NULL AND NOT private.crm_acl_at_stage(private.local_actor(p_token),p_request,p_board,p_to_stage,'requests.wip_override')
 THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
 RETURN private.crm_request_handoff_many(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsibles);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_initial_fields_apply(p_token text, p_request uuid, p_values jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; f private.crm_field_definitions%ROWTYPE;
BEGIN
 SELECT * INTO STRICT q FROM private.crm_requests WHERE id=p_request;
 IF jsonb_typeof(p_values) IS DISTINCT FROM 'object' OR pg_column_size(p_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_values))>100 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_values<>'{}'::jsonb AND (
 NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',q.process_id,q.department_id,q.team_id)
 OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',q.process_id,q.department_id,q.team_id))
 THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=private.local_actor(p_token);
 FOR k,val IN SELECT key,value FROM jsonb_each(p_values) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d WHERE d.version_id=q.version_id AND d.field_key=k AND private.crm_acl_request_field_access(private.local_actor(p_token),q.id,d.field_key)='edit';
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
  INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val);
 END LOOP;
 IF NOT private.crm_required_fields_ready(q.id,ARRAY(SELECT field_key FROM private.crm_field_definitions WHERE version_id=q.version_id AND required_at_create))
 THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_visible_missing_required_fields(p_request uuid, p_keys text[], p_actor uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label) ORDER BY d.position),'[]'::jsonb)
 FROM private.crm_requests q JOIN private.crm_field_definitions d ON d.version_id=q.version_id
 JOIN public.profiles p ON p.id=p_actor
 WHERE q.id=p_request AND d.field_key=ANY(p_keys) AND private.crm_acl_request_field_access(p_actor,q.id,d.field_key)<>'hidden'
 AND NOT EXISTS(SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=q.id AND x.field_key=d.field_key)
$function$;

CREATE OR REPLACE FUNCTION private.crm_request_create_once_fields(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text, p_employees uuid[], p_expected_version uuid, p_initial_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_digest bytea; v_existing private.crm_request_creation_keys%ROWTYPE; v_result jsonb; v_ids uuid[]; v_payload jsonb;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_operation_id IS NULL OR p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid creation operation' USING errcode='22023';
 END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_wip_reason IS NOT NULL AND length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid capacity override reason' USING errcode='22023'; END IF;
 v_ids:=private.crm_normalize_responsibles(p_employees);
 v_payload:=(CASE WHEN p_wip_reason IS NULL THEN jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description)
 ELSE jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description,'wip_override',regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) END);
 IF cardinality(v_ids)>0 THEN v_payload:=v_payload||jsonb_build_array('responsibles',to_jsonb(v_ids)); END IF;
 IF jsonb_typeof(p_initial_values) IS DISTINCT FROM 'object' OR pg_column_size(p_initial_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_expected_version IS NOT NULL THEN v_payload:=v_payload||jsonb_build_array('field_version',p_expected_version,'initial_fields',p_initial_values); END IF;
 IF p_expected_version IS NULL AND p_initial_values<>'{}'::jsonb THEN RAISE EXCEPTION 'Field version required' USING errcode='22023'; END IF;
 v_digest:=extensions.digest(v_payload::text,'sha256');
 -- Unique constraint serializes identical actor/key submissions, including
 -- concurrent transactions. An exception rolls back both receipt and request.
 INSERT INTO private.crm_request_creation_keys(actor_id,operation_id,payload_digest)
 VALUES(v_actor,p_operation_id,v_digest) ON CONFLICT(actor_id,operation_id) DO NOTHING;
 SELECT * INTO STRICT v_existing FROM private.crm_request_creation_keys
 WHERE actor_id=v_actor AND operation_id=p_operation_id FOR UPDATE;
 IF v_existing.payload_digest IS DISTINCT FROM v_digest
 THEN RAISE EXCEPTION 'Creation operation payload mismatch' USING errcode='22023'; END IF;
 IF v_existing.receipt IS NOT NULL THEN
  IF cardinality(v_ids)>0 AND (NOT private.crm_has_request_permission(p_token,'tasks.view_details',v_existing.request_id) OR NOT private.crm_has_request_permission(p_token,'tasks.assign',v_existing.request_id)) THEN RAISE EXCEPTION 'Initial assignment replay denied' USING errcode='42501'; END IF;
  IF p_wip_reason IS NOT NULL AND NOT private.crm_has_request_permission(p_token,'requests.wip_override',v_existing.request_id) THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
  IF p_initial_values<>'{}'::jsonb AND (NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
   OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team)
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_initial_values) k WHERE NOT EXISTS(
    SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages s ON s.version_id=q.version_id AND s.is_initial JOIN public.profiles p ON p.id=v_actor WHERE q.id=v_existing.request_id AND private.crm_acl_prospective_field_access(v_actor,p_process,p_department,p_team,q.version_id,s.id,k)='edit')))
  THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,v_ids,p_expected_version,p_initial_values);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_participant_eligible(p_request uuid, p_user uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(
 SELECT 1 FROM private.crm_requests q JOIN public.profiles p ON p.id=p_user AND p.active
 JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system
 JOIN public.app_users u ON u.id=p.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now())
 WHERE q.id=p_request AND p.role NOT IN ('superuser','pending') AND private.crm_acl_participant_on_primary(q.id,p_user)
 AND (q.team_id IS NOT NULL AND EXISTS(SELECT 1 FROM private.e1_team_members m
 JOIN private.e1_teams t ON t.id=m.team_id AND t.active JOIN private.e1_departments d ON d.id=t.department_id AND d.active
 WHERE m.team_id=q.team_id AND m.user_id=p.id AND m.active)
 OR q.team_id IS NULL AND (q.department_id IS NULL OR EXISTS(SELECT 1 FROM private.e1_department_members m
 JOIN private.e1_departments d ON d.id=m.department_id AND d.active WHERE m.department_id=q.department_id AND m.user_id=p.id AND m.active)))
 );
$function$;

CREATE OR REPLACE FUNCTION private.crm_validate_stage_responsible(p_token text, p_request uuid, p_stage uuid, p_employee uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_role text;
BEGIN
 IF p_employee IS NOT NULL THEN
  IF NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
  OR NOT private.crm_has_request_permission(p_token,'tasks.assign',p_request)
  OR NOT EXISTS(SELECT 1 FROM private.crm_request_participants x WHERE x.request_id=p_request AND x.user_id=p_employee)
  THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
  -- E1 configuration and request locks are already held by the caller.
  -- Legacy account/profile mutations do not all use the same lock order.
  -- Compatible shared row locks permit concurrent assignments; NOWAIT
  -- rejects a competing write instead of introducing a lock-order deadlock.
  BEGIN
   PERFORM 1 FROM public.app_users WHERE id=p_employee FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
   SELECT role INTO v_role FROM public.profiles WHERE id=p_employee FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
   PERFORM 1 FROM public.app_roles WHERE slug=v_role FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
  EXCEPTION WHEN lock_not_available THEN
   RAISE EXCEPTION 'Employee eligibility changed; refresh and retry' USING errcode='40001';
  END;
  -- Re-evaluate only after acquiring locks. Read-time membership is serialized
  -- by the E1 guard; status/role/account writers now conflict with row locks.
  IF NOT private.crm_participant_eligible(p_request,p_employee) OR NOT private.crm_acl_candidate_stage(p_request,p_employee,p_stage) THEN
   RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=p_stage AND s.version_id=q.version_id AND NOT s.is_terminal WHERE q.id=p_request)
  THEN RAISE EXCEPTION 'Invalid responsible stage' USING errcode='22023'; END IF;
 END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_completion_status(p_request uuid, p_to_stage uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE e private.crm_process_transitions%ROWTYPE; total integer; valid_count integer; needed integer;
BEGIN
 SELECT t.* INTO e FROM private.crm_requests q JOIN private.crm_process_transitions t ON t.version_id=q.version_id AND t.from_stage_id=q.stage_id AND t.to_stage_id=p_to_stage WHERE q.id=p_request;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT count(*) INTO total FROM private.crm_request_responsibles WHERE request_id=p_request;
 SELECT count(*) INTO valid_count FROM private.crm_request_transition_approvals a WHERE a.request_id=p_request AND a.version_id=e.version_id AND a.from_stage_id=e.from_stage_id AND a.to_stage_id=e.to_stage_id AND private.crm_completion_eligible(p_request,a.user_id) AND private.crm_acl_request_edge_allowed(a.user_id,p_request,p_to_stage);
 needed:=CASE e.completion_mode WHEN 'none' THEN 0 WHEN 'one' THEN 1 WHEN 'all' THEN greatest(total,1) ELSE e.completion_count END;
 RETURN jsonb_build_object('mode',e.completion_mode,'required',needed,'confirmed',valid_count,'responsible_count',total,'ready',valid_count>=needed,
 'my_approved',EXISTS(SELECT 1 FROM private.crm_request_transition_approvals a WHERE a.request_id=p_request AND a.version_id=e.version_id AND a.from_stage_id=e.from_stage_id AND a.to_stage_id=e.to_stage_id AND a.user_id=p_actor),
 'can_approve',e.completion_mode<>'none' AND private.crm_completion_eligible(p_request,p_actor) AND private.crm_acl_request_edge_allowed(p_actor,p_request,p_to_stage));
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
 'priority',q.priority,'process_id',q.process_id,'process_name',p.name,'stage_id',q.stage_id,'stage_name',s.name,
 'version_id',q.version_id,'revision',q.revision::text,'terminal',s.is_terminal,
 'responsible_required',s.responsible_required,
 'stage_responsible_ids',private.crm_responsible_ids(q.id),
 'stage_responsibles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',z.user_id,'name',rp.full_name,'needs_review',NOT private.crm_participant_eligible(q.id,z.user_id)) ORDER BY rp.full_name,z.user_id) FROM private.crm_request_responsibles z JOIN public.profiles rp ON rp.id=z.user_id WHERE z.request_id=q.id),'[]'::jsonb),
 'can_view_wip_audit',private.crm_has_request_permission(p_token,'requests.wip_audit_view',q.id),
 'can_override_wip',private.crm_has_request_permission(p_token,'requests.wip_override',q.id),
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none' AND private.crm_acl_request_edge_allowed(v_actor,q.id,e.to_stage_id)),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) OR NOT private.crm_field_condition_groups_ready(q.id,e.field_conditions,e.field_condition_groups) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND private.crm_acl_request_transition_allowed(v_actor,q.id,e.to_stage_id)),'[]'::jsonb) ELSE '[]'::jsonb END)
 INTO v_result FROM private.crm_requests q JOIN private.e1_processes p ON p.id=q.process_id
 JOIN private.crm_process_versions v ON v.id=q.version_id
 JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields(p_token text, p_request uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'help_text',f.help_text,'section',f.detail_section,'value',x.value,'editable',editable AND private.crm_acl_request_field_access(actor,q.id,f.field_key)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_acl_request_field_access(actor,q.id,f.field_key)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=q.version_id),'detail',items));
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields_set(p_token text, p_request uuid, p_expected_revision bigint, p_patch jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; old_val jsonb; f private.crm_field_definitions%ROWTYPE; changed_count integer:=0; rev bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) OR NOT private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF jsonb_typeof(p_patch) IS DISTINCT FROM 'object' OR pg_column_size(p_patch)>524288 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_patch)) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 -- Validate and authorize the complete patch before any write.
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d WHERE d.version_id=q.version_id AND d.field_key=k AND private.crm_acl_request_field_access(actor,q.id,d.field_key)='edit';
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF val<>'null'::jsonb AND NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
 END LOOP;
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT value INTO old_val FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  IF coalesce(old_val,'null'::jsonb)=val THEN CONTINUE; END IF;
  IF val='null'::jsonb THEN DELETE FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  ELSE INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val)
   ON CONFLICT(request_id,field_key) DO UPDATE SET value=excluded.value; END IF;
  changed_count:=changed_count+1;
 END LOOP;
 IF changed_count=0 THEN RETURN jsonb_build_object('id',q.id,'revision',q.revision::text,'changed',false); END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=q.id RETURNING revision INTO rev;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields) VALUES(q.id,actor,rev,'request.custom_fields.updated','{}'::jsonb);
 RETURN jsonb_build_object('id',q.id,'revision',rev::text,'changed',true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_field_options(p_token text, p_process uuid, p_department uuid, p_team uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_acl_prospective_field_access(actor,p_process,p_department,p_team,d.version_id,v_stage,d.field_key)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'help_text',d.help_text,'section',coalesce(d.create_section,d.detail_section),'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY coalesce(d.create_position,d.position),d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_acl_prospective_field_access(actor,p_process,p_department,p_team,d.version_id,v_stage,d.field_key)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=v_version),'create',items));
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_responsible_options(p_token text, p_process uuid, p_department uuid, p_team uuid, p_limit integer, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; required boolean; v_version uuid; v_items jsonb:='[]'; v_next integer; v_can_assign boolean;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Invalid options page' USING errcode='22023'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 SELECT responsible_required INTO required FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 IF NOT FOUND OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 v_can_assign:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'tasks.assign',p_process,p_department,p_team);
 IF v_can_assign THEN
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name) ORDER BY x.full_name,x.id),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id,p.full_name FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system
 JOIN public.app_users u ON u.id=p.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now())
 WHERE p.active AND p.id<>v_actor AND p.role NOT IN ('superuser','pending')
 AND EXISTS(SELECT 1 FROM private.crm_primary_boards pb JOIN private.crm_process_stages s ON s.version_id=v_version AND s.is_initial
 WHERE pb.process_id=p_process AND private.crm_acl_scope_allowed(pb.board_id,p.id,'tasks.view_details',v_version,s.id,private.crm_acl_context_scopes(p.id,p_department,p_team,false,true)))
 AND (p_team IS NOT NULL AND EXISTS(SELECT 1 FROM private.e1_team_members m WHERE m.team_id=p_team AND m.user_id=p.id AND m.active)
 OR p_team IS NULL AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_department_members m WHERE m.department_id=p_department AND m.user_id=p.id AND m.active)))
 ORDER BY p.full_name,p.id LIMIT p_limit+1 OFFSET p_offset) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 END IF;
 RETURN jsonb_build_object('responsible_required',required,'can_assign',v_can_assign,'can_override_wip',private.crm_has_prospective_request_permission(p_token,'requests.wip_override',p_process,p_department,p_team),'items',v_items,'next_offset',v_next);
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
 -- Preserve the existing payload digest and key across both creation entry points.
 return public.local_crm_request_create_configured(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_employees,p_wip_reason,p_expected_version,p_initial_values);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_get(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_revision bigint; v_result jsonb; v_contexts jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select a.revision into v_revision from private.e1_admin_state a join public.profiles p on p.id=a.owner_id and p.role='superuser' where a.singleton and a.owner_id=v_actor;
 if found then
  v_result:=private.crm_board_config(p_board)||jsonb_build_object('configuration_revision',v_revision::text);
 else
  select jsonb_build_object('id',b.id,'name',b.name,'active',b.active,'columns',
   coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name) order by c.position) from private.crm_board_columns c where c.board_id=b.id),'[]'::jsonb))
  into v_result from private.crm_boards b where b.id=p_board;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('process_id',p.id,'version_id',v.id) order by p.id),'[]'::jsonb) into v_contexts
 from private.e1_processes p
 join lateral (select id from private.crm_process_versions where process_id=p.id and published_at is not null order by version_no desc limit 1) v on true
 where p.active and (v_result->>'active')::boolean
 and exists(select 1 from private.crm_process_stages s join private.crm_board_stage_map m on m.stage_id=s.id where s.version_id=v.id and s.is_initial and m.board_id=p_board)
 and private.crm_validate_process_graph(v.id)
 and exists(select 1 from (
  select null::uuid department_id,null::uuid team_id
  union all select d.id,null::uuid from private.e1_departments d where d.active
  union all select d.id,t.id from private.e1_teams t join private.e1_departments d on d.id=t.department_id where t.active and d.active
 ) c where private.crm_acl_prospective_allowed(v_actor,'tasks.create',p.id,c.department_id,c.team_id,p_board));
 return v_result||jsonb_build_object('creation_contexts',v_contexts);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_cards(p_token text, p_board uuid, p_column uuid, p_limit integer, p_before bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) OR NOT EXISTS(SELECT 1 FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid card page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'process_id',q.process_id,'process_name',q.process_name,
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,s.name stage_name,r.revision,s.is_terminal terminal
 FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.e1_processes p ON p.id=r.process_id JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column AND (p_before IS NULL OR r.number<p_before)
 AND private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',r.id,p_board)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_cards_filtered(p_token text, p_board uuid, p_column uuid, p_limit integer, p_before bigint, p_search text, p_terminal boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text; v_search text:=btrim(coalesce(p_search,''));
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) OR NOT EXISTS(SELECT 1 FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF length(v_search)>120 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid card page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'process_id',q.process_id,'process_name',q.process_name,
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal,'priority',q.priority,'responsible_group',(select case when count(*)=0 then jsonb_build_object('id','unassigned','name','Без ответственного') when count(*)=1 then jsonb_build_object('id',min(rr.user_id::text),'name',min(pf.full_name)) else jsonb_build_object('id','multiple','name','Несколько ответственных') end from private.crm_request_responsibles rr join public.profiles pf on pf.id=rr.user_id and pf.active where rr.request_id=q.id)) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,s.name stage_name,r.revision,s.is_terminal terminal,r.priority
 FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.e1_processes p ON p.id=r.process_id JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column AND (p_before IS NULL OR r.number<p_before)
 AND (p_terminal IS NULL OR s.is_terminal=p_terminal)
 AND (v_search='' OR r.number::text=v_search OR strpos(lower(r.title),lower(v_search))>0)
 AND private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',r.id,p_board)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_wip_warnings(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_board jsonb; v_items jsonb;
BEGIN
 v_board:=public.local_crm_board_get(p_token,p_board);
 SELECT coalesce(jsonb_agg(jsonb_build_object('column_id',c.id,'warning_limit',c.wip_warning_limit,
 'visible_active_count',CASE WHEN c.wip_warning_limit IS NOT NULL THEN q.n::text ELSE NULL END,
 'warning',c.wip_warning_limit IS NOT NULL AND q.n>=c.wip_warning_limit) ORDER BY c.position),'[]'::jsonb)
 INTO v_items FROM private.crm_board_columns c
 LEFT JOIN LATERAL (
 SELECT count(*) n FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id AND NOT s.is_terminal
 WHERE c.wip_warning_limit IS NOT NULL AND m.board_id=c.board_id AND m.column_id=c.id
 AND private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',r.id,p_board)
 ) q ON true WHERE c.board_id=p_board;
 RETURN jsonb_build_object('items',v_items)||
 CASE WHEN v_board ? 'configuration_revision' THEN jsonb_build_object('configuration_revision',v_board->>'configuration_revision') ELSE '{}'::jsonb END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_move_options(p_token text, p_board uuid, p_request uuid, p_source uuid, p_expected_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_detail jsonb; v_choices jsonb;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board)
 OR NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF NOT private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',p_request,p_board) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 v_detail:=public.local_crm_request_detail(p_token,p_request);
 IF p_expected_revision IS DISTINCT FROM (v_detail->>'revision')::bigint
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND column_id=p_source AND stage_id=(v_detail->>'stage_id')::uuid)
 THEN RAISE EXCEPTION 'Board or request changed' USING errcode='40001'; END IF;
 SELECT coalesce(jsonb_agg(t.choice||jsonb_build_object('column_id',c.id,'column_name',c.name)
 ORDER BY c.position,t.choice->>'name',t.choice->>'to_stage_id'),'[]'::jsonb) INTO v_choices
 FROM jsonb_array_elements(v_detail->'transitions') t(choice)
 JOIN private.crm_board_stage_map m ON m.board_id=p_board AND m.stage_id=(t.choice->>'to_stage_id')::uuid
 JOIN private.crm_board_columns c ON c.board_id=m.board_id AND c.id=m.column_id
 WHERE private.crm_acl_request_transition_allowed(private.local_actor(p_token),p_request,(t.choice->>'to_stage_id')::uuid,p_board);
 RETURN jsonb_build_object('request_id',p_request,'revision',v_detail->>'revision','source_column_id',p_source,'choices',v_choices);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_transition_approval_set(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_approved boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE q private.crm_requests%ROWTYPE; actor uuid; v_revision bigint; st jsonb; present boolean;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_completion_eligible(p_request,actor) OR NOT private.crm_acl_request_edge_allowed(actor,p_request,p_to_stage) THEN RAISE EXCEPTION 'Approval access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF p_approved IS NULL OR NOT EXISTS(SELECT 1 FROM private.crm_process_versions v JOIN private.crm_process_stages s ON s.version_id=v.id WHERE v.id=q.version_id AND v.published_at IS NOT NULL AND s.id=q.stage_id AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Invalid approval' USING errcode='22023'; END IF;
 st:=private.crm_completion_status(p_request,p_to_stage,actor);
 IF st IS NULL OR st->>'mode'='none' THEN RAISE EXCEPTION 'Approval unavailable' USING errcode='55000'; END IF;
 present:=(st->>'my_approved')::boolean;
 IF present=p_approved THEN RETURN jsonb_build_object('id',p_request,'revision',q.revision::text,'changed',false,'completion',st); END IF;
 IF p_approved THEN INSERT INTO private.crm_request_transition_approvals(request_id,version_id,from_stage_id,to_stage_id,user_id) VALUES(q.id,q.version_id,q.stage_id,p_to_stage,actor);
 ELSE DELETE FROM private.crm_request_transition_approvals WHERE request_id=q.id AND to_stage_id=p_to_stage AND user_id=actor; END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=q.id RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(q.id,actor,v_revision,CASE WHEN p_approved THEN 'request.transition.approved' ELSE 'request.transition.approval_withdrawn' END,jsonb_build_object('from_stage_id',q.stage_id,'to_stage_id',p_to_stage));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'changed',true,'completion',private.crm_completion_status(p_request,p_to_stage,actor));
END;
$function$;

-- Legacy role predicates are no longer used for runtime field or transition access.
-- Keep signatures private for existing definition dependencies; fail closed for non-owner.
CREATE OR REPLACE FUNCTION private.crm_effective_field_access(p_version uuid,p_stage uuid,p_key text,p_role text)
RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT CASE WHEN p_role='superuser' AND EXISTS(SELECT 1 FROM private.crm_field_definitions d JOIN private.crm_process_stages s ON s.version_id=d.version_id WHERE d.version_id=p_version AND d.field_key=p_key AND s.id=p_stage) THEN 'edit' ELSE 'hidden' END;
$$;
CREATE OR REPLACE FUNCTION private.crm_owner_transition_access(p_actor uuid,p_version uuid,p_from uuid,p_to uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_acl_owner(p_actor) AND EXISTS(SELECT 1 FROM private.crm_process_transitions WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to);
$$;
