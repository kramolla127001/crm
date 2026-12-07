-- E3: scoped search and lifecycle filter; presentation is not field authorization.
ALTER TABLE private.crm_boards ADD COLUMN card_fields text[] NOT NULL
 DEFAULT ARRAY['number','process_name','stage_name','terminal']::text[]
 CHECK (card_fields <@ ARRAY['number','process_name','stage_name','terminal']::text[]
 AND array_position(card_fields,NULL) IS NULL AND cardinality(card_fields)<=4);
CREATE FUNCTION public.local_crm_board_cards_filtered(p_token text,p_board uuid,p_column uuid,p_limit integer,p_before bigint,p_search text,p_terminal boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_items jsonb; v_next text; v_search text:=btrim(coalesce(p_search,''));
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) OR NOT EXISTS(SELECT 1 FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF length(v_search)>120 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid card page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'process_id',q.process_id,'process_name',q.process_name,
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,s.name stage_name,r.revision,s.is_terminal terminal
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
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_cards_filtered(text,uuid,uuid,integer,bigint,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_cards_filtered(text,uuid,uuid,integer,bigint,text,boolean) TO service_role;

CREATE FUNCTION public.local_crm_board_display(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_board jsonb; v_fields text[];
BEGIN
 v_board:=public.local_crm_board_get(p_token,p_board);
 SELECT card_fields INTO STRICT v_fields FROM private.crm_boards WHERE id=p_board;
 RETURN jsonb_build_object('card_fields',to_jsonb(v_fields)) ||
 CASE WHEN v_board ? 'configuration_revision' THEN jsonb_build_object('configuration_revision',v_board->>'configuration_revision') ELSE '{}'::jsonb END;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_display(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_display(text,uuid) TO service_role;
CREATE FUNCTION public.local_crm_board_display_set(p_token text,p_board uuid,p_expected_revision bigint,p_fields text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old text[]; v_fields text[]; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_fields IS NULL OR cardinality(p_fields)>4 OR array_position(p_fields,NULL) IS NOT NULL
 OR NOT (p_fields <@ ARRAY['number','process_name','stage_name','terminal']::text[])
 OR cardinality(p_fields)<>(SELECT count(DISTINCT x) FROM unnest(p_fields) x)
 THEN RAISE EXCEPTION 'Invalid card fields' USING errcode='22023'; END IF;
 SELECT card_fields INTO v_old FROM private.crm_boards WHERE id=p_board;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(x ORDER BY ord),ARRAY[]::text[]) INTO v_fields
 FROM unnest(ARRAY['number','process_name','stage_name','terminal']::text[]) WITH ORDINALITY AS f(x,ord)
 WHERE x=ANY(p_fields);
 IF v_old IS DISTINCT FROM v_fields THEN
  UPDATE private.crm_boards SET card_fields=v_fields WHERE id=p_board;
  v_revision:=private.e1_admin_record(v_actor,'board.display.set',p_board::text,jsonb_build_object('card_fields',v_old),jsonb_build_object('card_fields',v_fields));
 ELSE v_revision:=p_expected_revision; END IF;
 RETURN jsonb_build_object('card_fields',v_fields,'configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_display_set(text,uuid,bigint,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_display_set(text,uuid,bigint,text[]) TO service_role;
