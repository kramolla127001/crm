-- Explicit, transaction-bound context for a request opened from a board.
-- Calls only the existing typed RPCs; no dynamic SQL or ambient session context.
CREATE OR REPLACE FUNCTION public.local_crm_request_in_board(p_token text,p_board uuid,p_request uuid,p_action text,p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; result jsonb; items jsonb; target uuid; rev bigint; reason text; employees uuid[];
 write_action boolean;
BEGIN
 IF p_board IS NULL OR p_request IS NULL OR p_action IS NULL OR jsonb_typeof(p_args) IS DISTINCT FROM 'object' OR pg_column_size(p_args)>1048576 THEN
  RAISE EXCEPTION 'Invalid board request context' USING errcode='22023'; END IF;
 IF p_action NOT IN ('detail','fields','history','participants','wip_audit','edit_description','fields_set','participant_set','responsibles_set','transition','handoff_many','approval_set') THEN
  RAISE EXCEPTION 'Unknown board request action' USING errcode='22023'; END IF;
 write_action:=p_action IN ('edit_description','fields_set','participant_set','responsibles_set','transition','handoff_many','approval_set');
 -- Consistent configuration, account and request lock order, also for reads.
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF write_action THEN SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 ELSE SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR SHARE; END IF;
 IF NOT FOUND OR NOT private.crm_acl_board_visible_for_user(p_board,actor)
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map m WHERE m.board_id=p_board AND m.stage_id=q.stage_id)
 OR NOT private.crm_acl_request_allowed(actor,'tasks.view_details',p_request,p_board) THEN
  RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF write_action THEN
  IF jsonb_typeof(p_args->'revision') IS DISTINCT FROM 'string' OR (p_args->>'revision') !~ '^(0|[1-9][0-9]{0,18})$' THEN RAISE EXCEPTION 'Invalid revision' USING errcode='22023'; END IF;
  rev:=(p_args->>'revision')::bigint;
  IF rev IS DISTINCT FROM q.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 END IF;
 IF p_action IN ('transition','handoff_many','approval_set') THEN
  target:=(p_args->>'to_stage_id')::uuid;
  IF NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND stage_id=target) THEN RAISE EXCEPTION 'Target unavailable on board' USING errcode='42501'; END IF;
 END IF;
 CASE p_action
 WHEN 'detail' THEN
  result:=public.local_crm_request_detail(p_token,p_request);
  SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('missing_required_fields',coalesce(
   (SELECT jsonb_agg(f.item ORDER BY f.ord) FROM jsonb_array_elements(coalesce(x.item->'missing_required_fields','[]'::jsonb)) WITH ORDINALITY f(item,ord)
    WHERE private.crm_acl_request_field_access(actor,p_request,f.item->>'key',p_board)<>'hidden'),'[]'::jsonb)) ORDER BY x.ord),'[]'::jsonb) INTO items
  FROM jsonb_array_elements(result->'transitions') WITH ORDINALITY x(item,ord)
  WHERE private.crm_acl_request_transition_allowed(actor,p_request,(x.item->>'to_stage_id')::uuid,p_board)
   AND EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND stage_id=(x.item->>'to_stage_id')::uuid);
  result:=result||jsonb_build_object('transitions',items,
   'can_edit_description',(result->>'can_edit_description')::boolean AND private.crm_acl_request_allowed(actor,'tasks.edit_description',p_request,p_board),
   'can_assign_responsible',(result->>'can_assign_responsible')::boolean AND private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board),
   'can_view_wip_audit',(result->>'can_view_wip_audit')::boolean AND private.crm_acl_request_allowed(actor,'requests.wip_audit_view',p_request,p_board),
   'can_override_wip',(result->>'can_override_wip')::boolean AND private.crm_acl_request_allowed(actor,'requests.wip_override',p_request,p_board));
  SELECT coalesce(jsonb_agg(x.item ORDER BY x.ord),'[]'::jsonb) INTO items
   FROM jsonb_array_elements(result->'completion_options') WITH ORDINALITY x(item,ord)
   WHERE private.crm_acl_request_allowed(actor,'requests.approve_transition',p_request,p_board)
   AND private.crm_acl_request_edge_allowed(actor,p_request,(x.item->>'to_stage_id')::uuid,p_board)
   AND EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND stage_id=(x.item->>'to_stage_id')::uuid);
  RETURN result||jsonb_build_object('completion_options',items);
 WHEN 'fields' THEN
  result:=public.local_crm_request_fields(p_token,p_request);
  SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('editable',(x.item->>'editable')::boolean AND private.crm_acl_request_field_access(actor,p_request,x.item->>'key',p_board)='edit') ORDER BY x.ord),'[]'::jsonb) INTO items
  FROM jsonb_array_elements(result->'items') WITH ORDINALITY x(item,ord)
  WHERE private.crm_acl_request_field_access(actor,p_request,x.item->>'key',p_board)<>'hidden';
  RETURN result||jsonb_build_object('items',items);
 WHEN 'history' THEN
  IF NOT private.crm_acl_request_allowed(actor,'history.view',p_request,p_board) THEN RAISE EXCEPTION 'History access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_history(p_token,p_request,(p_args->>'limit')::int,(p_args->>'before')::bigint);
 WHEN 'wip_audit' THEN
  IF NOT private.crm_acl_request_allowed(actor,'requests.wip_audit_view',p_request,p_board) THEN RAISE EXCEPTION 'Audit access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_wip_audit(p_token,p_request,(p_args->>'limit')::int,(p_args->>'before')::bigint);
 WHEN 'participants' THEN
  IF NOT private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board) THEN RAISE EXCEPTION 'Assignment access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_participants(p_token,p_request,(p_args->>'limit')::int,(p_args->>'offset')::int);
 WHEN 'edit_description' THEN
  IF NOT private.crm_acl_request_allowed(actor,'tasks.edit_description',p_request,p_board) THEN RAISE EXCEPTION 'Description access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_edit_description(p_token,p_request,rev,p_args->>'description');
 WHEN 'fields_set' THEN
  IF NOT private.crm_acl_request_allowed(actor,'requests.edit_fields',p_request,p_board) OR jsonb_typeof(p_args->'patch') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_args->'patch') k WHERE private.crm_acl_request_field_access(actor,p_request,k,p_board)<>'edit') THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_fields_set(p_token,p_request,rev,p_args->'patch');
 WHEN 'participant_set' THEN
  IF NOT private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board) THEN RAISE EXCEPTION 'Assignment access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_participant_set(p_token,p_request,rev,(p_args->>'user_id')::uuid,(p_args->>'active')::boolean);
 WHEN 'responsibles_set' THEN
  IF NOT private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board) THEN RAISE EXCEPTION 'Assignment access denied' USING errcode='42501'; END IF;
  reason:=p_args->>'wip_reason';
  IF reason IS NOT NULL AND NOT private.crm_acl_request_allowed(actor,'requests.wip_override',p_request,p_board) THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
  IF jsonb_typeof(p_args->'employee_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_args->'employee_ids')>100 THEN RAISE EXCEPTION 'Invalid employees' USING errcode='22023'; END IF;
  SELECT ARRAY(SELECT x::uuid FROM jsonb_array_elements_text(p_args->'employee_ids') x) INTO employees;
  RETURN public.local_crm_request_responsibles_set(p_token,p_request,rev,employees,reason);
 WHEN 'transition' THEN
  IF NOT private.crm_acl_request_transition_allowed(actor,p_request,target,p_board) THEN RAISE EXCEPTION 'Transition access denied' USING errcode='42501'; END IF;
  IF cardinality(private.crm_responsible_ids(p_request))>0 AND EXISTS(SELECT 1 FROM private.crm_process_stages WHERE id=target AND NOT is_terminal)
  AND NOT private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board) THEN RAISE EXCEPTION 'Assignment access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_transition_checked(p_token,p_request,rev,target,(p_args->>'confirmed')::boolean);
 WHEN 'handoff_many' THEN
  IF NOT private.crm_acl_request_transition_allowed(actor,p_request,target,p_board) THEN RAISE EXCEPTION 'Transition access denied' USING errcode='42501'; END IF;
  IF jsonb_typeof(p_args->'next_responsible_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p_args->'next_responsible_ids')>100 THEN RAISE EXCEPTION 'Invalid employees' USING errcode='22023'; END IF;
  SELECT ARRAY(SELECT x::uuid FROM jsonb_array_elements_text(p_args->'next_responsible_ids') x) INTO employees;
  IF (cardinality(employees)>0 OR (private.crm_responsible_ids(p_request) IS DISTINCT FROM private.crm_normalize_responsibles(employees) AND EXISTS(SELECT 1 FROM private.crm_process_stages WHERE id=target AND NOT is_terminal)))
  AND NOT private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board) THEN RAISE EXCEPTION 'Assignment access denied' USING errcode='42501'; END IF;
  reason:=p_args->>'wip_reason';
  IF reason IS NOT NULL AND NOT private.crm_acl_at_stage(actor,p_request,p_board,target,'requests.wip_override') THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_handoff_many(p_token,p_request,rev,target,(p_args->>'confirmed')::boolean,employees,reason);
 WHEN 'approval_set' THEN
  IF NOT private.crm_acl_request_allowed(actor,'requests.approve_transition',p_request,p_board) OR NOT private.crm_acl_request_edge_allowed(actor,p_request,target,p_board) THEN RAISE EXCEPTION 'Approval access denied' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_transition_approval_set(p_token,p_request,rev,target,(p_args->>'approved')::boolean);
 ELSE RAISE EXCEPTION 'Unknown board request action' USING errcode='22023';
 END CASE;
END;
$$;
REVOKE ALL ON FUNCTION public.local_crm_request_in_board(text,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_request_in_board(text,uuid,uuid,text,jsonb) TO service_role;
