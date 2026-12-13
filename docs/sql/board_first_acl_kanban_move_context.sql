-- Kanban: server-owned immediate move readiness and contextual handoff.
-- Preflight is advisory, never a reservation. The existing transactional
-- WIP checker remains authoritative and does not permit automatic overrides.
CREATE FUNCTION private.crm_board_move_capacity_ready(p_request uuid,p_to_stage uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages dst
   ON dst.id=p_to_stage AND dst.version_id=q.version_id
  WHERE q.id=p_request AND (dst.is_terminal OR NOT EXISTS(
   SELECT 1 FROM private.crm_wip_rules w JOIN private.crm_wip_rule_stages s ON s.rule_id=w.id
   WHERE w.active AND w.process_id=q.process_id AND s.stage_id=p_to_stage
    AND (w.scope='global' OR (w.scope='department' AND w.department_id=q.department_id)
      OR (w.scope='team' AND w.team_id=q.team_id))
    AND NOT EXISTS(SELECT 1 FROM private.crm_wip_rule_stages prev WHERE prev.rule_id=w.id AND prev.stage_id=q.stage_id)
    AND (SELECT count(*) FROM private.crm_requests x
      JOIN private.crm_wip_rule_stages xs ON xs.stage_id=x.stage_id AND xs.rule_id=w.id
      JOIN private.crm_process_stages st ON st.id=x.stage_id AND st.version_id=x.version_id AND NOT st.is_terminal
      WHERE x.process_id=w.process_id AND (w.scope='global' OR
       (w.scope='department' AND x.department_id=w.department_id) OR
       (w.scope='team' AND x.team_id=w.team_id)))>=w.capacity
  )));
$f$;
REVOKE ALL ON FUNCTION private.crm_board_move_capacity_ready(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Explicit board context for details; active board and source mapping verified.
-- Use the same configuration/account/request locking as request-in-board reads.
CREATE OR REPLACE FUNCTION public.local_crm_board_move_options(p_token text,p_board uuid,p_request uuid,p_source uuid,p_expected_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_detail jsonb; v_choices jsonb; actor uuid; v_assign boolean; v_has_responsibles boolean;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 v_detail:=public.local_crm_request_in_board(p_token,p_board,p_request,'detail','{}'::jsonb);
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM (v_detail->>'revision')::bigint
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND column_id=p_source AND stage_id=(v_detail->>'stage_id')::uuid)
 THEN RAISE EXCEPTION 'Board or request changed' USING errcode='40001'; END IF;
 v_assign:=coalesce((v_detail->>'can_assign_responsible')::boolean,false);
 v_has_responsibles:=cardinality(private.crm_responsible_ids(p_request))>0;
 SELECT coalesce(jsonb_agg(t.choice||jsonb_build_object(
   'column_id',c.id,'column_name',c.name,
   'can_assign_responsible',v_assign,
   'can_override_wip',coalesce(
    private.crm_acl_at_stage(actor,p_request,p_board,m.stage_id,'requests.wip_override')
    AND (private.crm_acl_owner(actor) OR EXISTS(SELECT 1 FROM private.crm_requests q
      JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
      WHERE q.id=p_request AND private.crm_acl_at_stage(actor,p_request,pb.board_id,m.stage_id,'requests.wip_override'))),false),
   'wip_capacity_reached',NOT capacity.ready,
   'direct_allowed',c.id<>p_source AND t.choice->>'blocked_reason' IS NULL
      AND (t.choice->>'require_confirmation')::boolean IS FALSE
      AND (t.choice->>'responsible_required')::boolean IS FALSE
      AND ((t.choice->>'terminal')::boolean IS TRUE OR NOT v_has_responsibles OR v_assign)
      AND capacity.ready)
   ORDER BY c.position,t.choice->>'name',t.choice->>'to_stage_id'),'[]'::jsonb) INTO v_choices
 FROM jsonb_array_elements(v_detail->'transitions') t(choice)
 JOIN private.crm_board_stage_map m ON m.board_id=p_board AND m.stage_id=(t.choice->>'to_stage_id')::uuid
 JOIN private.crm_board_columns c ON c.board_id=m.board_id AND c.id=m.column_id
 CROSS JOIN LATERAL (SELECT private.crm_board_move_capacity_ready(p_request,m.stage_id) AS ready) capacity
 WHERE (t.choice->>'terminal')::boolean IS TRUE
 OR v_assign OR (NOT v_has_responsibles AND (t.choice->>'responsible_required')::boolean IS FALSE);
 RETURN jsonb_build_object('request_id',p_request,'revision',v_detail->>'revision','source_column_id',p_source,'choices',v_choices);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_move_options(text,uuid,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_move_options(text,uuid,uuid,uuid,bigint) TO service_role;

-- Preserve existing transition, confirmation, responsibility, revision, WIP
-- and audit checks. Close the board-specific alternative assignment path.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('private.crm_board_handoff_many(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text,uuid[])'::regprocedure) INTO STRICT def;
 anchor:=' IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,''tasks.view_details'',p_request)';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected board handoff guard'; END IF;
 def:=replace(def,anchor,' IF NOT FOUND OR NOT private.crm_acl_request_allowed(private.local_actor(p_token),''tasks.view_details'',p_request,p_board)');
 anchor:=' RETURN private.crm_request_handoff_many(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsibles);';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected board handoff dispatch'; END IF;
 def:=replace(def,anchor,$guard$ PERFORM private.crm_lock_assignment_candidate(e) FROM unnest(private.crm_normalize_responsibles(p_next_responsibles)) e;
 IF EXISTS(SELECT 1 FROM unnest(p_next_responsibles) e
  WHERE NOT private.crm_acl_responsible_in_context(p_request,e,p_to_stage,p_board))
 THEN RAISE EXCEPTION 'Responsible unavailable on target stage in selected board' USING errcode='42501'; END IF;
$guard$||anchor);
 EXECUTE def;
END;
$migration$;
