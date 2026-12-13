-- Filter missing required field metadata under the selected board's ACL.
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
 SELECT coalesce(jsonb_agg(t.choice||jsonb_build_object('column_id',c.id,'column_name',c.name,
 'missing_required_fields',coalesce((SELECT jsonb_agg(f.item ORDER BY f.ord)
 FROM jsonb_array_elements(coalesce(t.choice->'missing_required_fields','[]'::jsonb)) WITH ORDINALITY AS f(item,ord)
 WHERE private.crm_acl_request_field_access(private.local_actor(p_token),p_request,f.item->>'key',p_board)<>'hidden'),'[]'::jsonb))
 ORDER BY c.position,t.choice->>'name',t.choice->>'to_stage_id'),'[]'::jsonb) INTO v_choices
 FROM jsonb_array_elements(v_detail->'transitions') t(choice)
 JOIN private.crm_board_stage_map m ON m.board_id=p_board AND m.stage_id=(t.choice->>'to_stage_id')::uuid
 JOIN private.crm_board_columns c ON c.board_id=m.board_id AND c.id=m.column_id
 WHERE private.crm_acl_request_transition_allowed(private.local_actor(p_token),p_request,(t.choice->>'to_stage_id')::uuid,p_board);
 RETURN jsonb_build_object('request_id',p_request,'revision',v_detail->>'revision','source_column_id',p_source,'choices',v_choices);
END;
$function$;
