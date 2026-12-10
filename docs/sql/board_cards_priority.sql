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
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal,'priority',q.priority) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,s.name stage_name,r.revision,s.is_terminal terminal,r.priority
 FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.e1_processes p ON p.id=r.process_id JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column AND (p_before IS NULL OR r.number<p_before)
 AND (p_terminal IS NULL OR s.is_terminal=p_terminal)
 AND (v_search='' OR r.number::text=v_search OR strpos(lower(r.title),lower(v_search))>0)
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;
