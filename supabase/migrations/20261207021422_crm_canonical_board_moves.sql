-- E3.4: board-constrained transitions. Never write stage or events independently.
CREATE FUNCTION public.local_crm_board_move_options(p_token text,p_board uuid,p_request uuid,p_source uuid,p_expected_revision bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_detail jsonb; v_choices jsonb;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board)
 OR NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 v_detail:=public.local_crm_request_detail(p_token,p_request);
 IF p_expected_revision IS DISTINCT FROM (v_detail->>'revision')::bigint
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND column_id=p_source AND stage_id=(v_detail->>'stage_id')::uuid)
 THEN RAISE EXCEPTION 'Board or request changed' USING errcode='40001'; END IF;
 SELECT coalesce(jsonb_agg(t.choice||jsonb_build_object('column_id',c.id,'column_name',c.name)
 ORDER BY c.position,t.choice->>'name',t.choice->>'to_stage_id'),'[]'::jsonb) INTO v_choices
 FROM jsonb_array_elements(v_detail->'transitions') t(choice)
 JOIN private.crm_board_stage_map m ON m.board_id=p_board AND m.stage_id=(t.choice->>'to_stage_id')::uuid
 JOIN private.crm_board_columns c ON c.board_id=m.board_id AND c.id=m.column_id;
 RETURN jsonb_build_object('request_id',p_request,'revision',v_detail->>'revision','source_column_id',p_source,'choices',v_choices);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_move_options(text,uuid,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_move_options(text,uuid,uuid,uuid,bigint) TO service_role;

CREATE FUNCTION public.local_crm_board_move(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_request private.crm_requests%ROWTYPE;
BEGIN
 -- Same lock order as canonical transition and admin configuration.
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board)
 OR NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND column_id=p_source AND stage_id=v_request.stage_id)
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map m JOIN private.crm_process_stages s ON s.id=m.stage_id
 WHERE m.board_id=p_board AND m.column_id=p_target AND m.stage_id=p_to_stage AND s.version_id=v_request.version_id)
 THEN RAISE EXCEPTION 'Board or request changed' USING errcode='40001'; END IF;
 RETURN public.local_crm_request_transition_checked(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_move(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_move(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean) TO service_role;
