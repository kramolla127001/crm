-- Advisory transition projections; actual mutations retain transactional checks.
CREATE OR REPLACE FUNCTION private.crm_board_move_capacity_ready(p_request uuid,p_to_stage uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages dst
   ON dst.id=p_to_stage AND dst.version_id=q.version_id
  WHERE q.id=p_request AND NOT EXISTS(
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
       (w.scope='team' AND x.team_id=w.team_id))) + CASE WHEN dst.is_terminal THEN 0 ELSE 1 END > w.capacity
  ));
$f$;
REVOKE ALL ON FUNCTION private.crm_board_move_capacity_ready(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_transition_client_access(p_user uuid,p_request uuid,p_target uuid,p_board uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT coalesce((SELECT jsonb_build_object(
   'can_assign_responsible',a.can_assign,
   'can_override_wip',a.can_override,
   'wip_capacity_reached',NOT a.capacity_ready,
   'can_handoff',dst.is_terminal OR a.can_assign OR (NOT a.has_responsibles AND NOT dst.responsible_required),
   'can_transition_without_responsibles',NOT dst.responsible_required
     AND (dst.is_terminal OR NOT a.has_responsibles OR a.can_assign)
     AND a.capacity_ready)
 FROM private.crm_requests q
 JOIN private.crm_process_stages dst ON dst.id=p_target AND dst.version_id=q.version_id
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
 CROSS JOIN LATERAL (SELECT
  private.crm_acl_request_allowed(p_user,'tasks.assign',q.id,p_board) AS can_assign,
  (private.crm_acl_owner(p_user) OR (pb.board_id IS NOT NULL
    AND private.crm_acl_at_stage(p_user,q.id,pb.board_id,dst.id,'tasks.view_details')
    AND private.crm_acl_at_stage(p_user,q.id,pb.board_id,dst.id,'requests.wip_override')))
    AND (p_board IS NULL OR private.crm_acl_at_stage(p_user,q.id,p_board,dst.id,'requests.wip_override')) AS can_override,
  cardinality(private.crm_responsible_ids(q.id))>0 AS has_responsibles,
  private.crm_board_move_capacity_ready(q.id,dst.id) AS capacity_ready) a
 WHERE q.id=p_request AND private.crm_acl_request_allowed(p_user,'tasks.view_details',q.id,p_board)
 AND private.crm_acl_request_transition_allowed(p_user,q.id,p_target,p_board)), '{}'::jsonb);
$f$;
REVOKE ALL ON FUNCTION private.crm_transition_client_access(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_request_detail(text,uuid)'::regprocedure) INTO STRICT def;
 anchor:=$old$ELSE null END) ORDER BY dest.position)$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected detail transition projection'; END IF;
 EXECUTE replace(def,anchor,$new$ELSE null END)||private.crm_transition_client_access(v_actor,q.id,dest.id,NULL::uuid) ORDER BY dest.position)$new$);

 SELECT pg_get_functiondef('public.local_crm_request_in_board(text,uuid,uuid,text,jsonb)'::regprocedure) INTO STRICT def;
 anchor:=$old$SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('missing_required_fields',coalesce($old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected contextual transition projection'; END IF;
 EXECUTE replace(def,anchor,$new$SELECT coalesce(jsonb_agg(x.item||private.crm_transition_client_access(actor,p_request,(x.item->>'to_stage_id')::uuid,p_board)||jsonb_build_object('missing_required_fields',coalesce($new$);

 SELECT pg_get_functiondef('public.local_crm_board_move_options(text,uuid,uuid,uuid,bigint)'::regprocedure) INTO STRICT def;
 anchor:=$old$'can_override_wip',coalesce(
    private.crm_acl_at_stage(actor,p_request,p_board,m.stage_id,'requests.wip_override')
    AND (private.crm_acl_owner(actor) OR EXISTS(SELECT 1 FROM private.crm_requests q
      JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
      WHERE q.id=p_request AND private.crm_acl_at_stage(actor,p_request,pb.board_id,m.stage_id,'requests.wip_override'))),false),$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected board move projection'; END IF;
 EXECUTE replace(def,anchor,$new$'can_override_wip',coalesce((t.choice->>'can_override_wip')::boolean,false),$new$);
END;
$migration$;
