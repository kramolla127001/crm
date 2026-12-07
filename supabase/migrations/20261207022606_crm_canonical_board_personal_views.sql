-- E3.5: personal preferences, never an access grant or a copy of request data.
CREATE TABLE private.crm_board_views (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 board_id uuid NOT NULL REFERENCES private.crm_boards(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 search text NOT NULL DEFAULT '' CHECK(length(search)<=120),
 terminal boolean,
 card_fields text[] CHECK(card_fields IS NULL OR (card_fields <@ ARRAY['number','process_name','stage_name','terminal']::text[] AND array_position(card_fields,NULL) IS NULL AND cardinality(card_fields)<=4)),
 active boolean NOT NULL DEFAULT true,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX crm_board_views_active_name ON private.crm_board_views(board_id,user_id,lower(name)) WHERE active;
ALTER TABLE private.crm_board_views ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_board_views FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_board_views(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_items jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text) ORDER BY lower(name),id),'[]'::jsonb)
 INTO v_items FROM private.crm_board_views WHERE board_id=p_board AND user_id=v_actor AND active;
 RETURN jsonb_build_object('items',v_items);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_views(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_views(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_board_view_save(p_token text,p_board uuid,p_view uuid,p_revision bigint,p_name text,p_search text,p_terminal boolean,p_fields text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_row private.crm_board_views%ROWTYPE; v_name text:=btrim(p_name); v_search text:=btrim(coalesce(p_search,'')); v_fields text[];
BEGIN
 -- Same admin lock order as board transitions. Per-board serialization bounds the active-view count.
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 PERFORM 1 FROM private.crm_boards WHERE id=p_board FOR UPDATE;
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 1 AND 120 OR length(v_search)>120 OR (p_view IS NULL)<>(p_revision IS NULL)
 OR (p_fields IS NOT NULL AND (cardinality(p_fields)>4 OR array_position(p_fields,NULL) IS NOT NULL
 OR NOT (p_fields <@ ARRAY['number','process_name','stage_name','terminal']::text[]) OR cardinality(p_fields)<>(SELECT count(DISTINCT x) FROM unnest(p_fields) x)))
 THEN RAISE EXCEPTION 'Invalid saved view' USING errcode='22023'; END IF;
 IF p_fields IS NOT NULL THEN
  SELECT coalesce(array_agg(x ORDER BY ord),ARRAY[]::text[]) INTO v_fields FROM unnest(ARRAY['number','process_name','stage_name','terminal']::text[]) WITH ORDINALITY AS f(x,ord) WHERE x=ANY(p_fields);
 END IF;
 IF p_view IS NULL THEN
  IF (SELECT count(*) FROM private.crm_board_views WHERE board_id=p_board AND user_id=v_actor AND active)>=20 THEN RAISE EXCEPTION 'Saved view limit' USING errcode='22023'; END IF;
  INSERT INTO private.crm_board_views(board_id,user_id,name,search,terminal,card_fields) VALUES(p_board,v_actor,v_name,v_search,p_terminal,v_fields) RETURNING * INTO v_row;
 ELSE
  SELECT * INTO v_row FROM private.crm_board_views WHERE id=p_view AND board_id=p_board AND user_id=v_actor AND active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Saved view access denied' USING errcode='42501'; END IF;
  IF v_row.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Saved view changed' USING errcode='40001'; END IF;
  IF (v_row.name,v_row.search,v_row.terminal,v_row.card_fields) IS DISTINCT FROM (v_name,v_search,p_terminal,v_fields) THEN
   UPDATE private.crm_board_views SET name=v_name,search=v_search,terminal=p_terminal,card_fields=v_fields,revision=revision+1,updated_at=now() WHERE id=p_view RETURNING * INTO v_row;
  END IF;
 END IF;
 RETURN jsonb_build_object('id',v_row.id,'name',v_row.name,'search',v_row.search,'terminal',v_row.terminal,'card_fields',v_row.card_fields,'revision',v_row.revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_view_save(text,uuid,uuid,bigint,text,text,boolean,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_view_save(text,uuid,uuid,bigint,text,text,boolean,text[]) TO service_role;

CREATE FUNCTION public.local_crm_board_view_archive(p_token text,p_board uuid,p_view uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_row private.crm_board_views%ROWTYPE;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 PERFORM 1 FROM private.crm_boards WHERE id=p_board FOR UPDATE;
 SELECT * INTO v_row FROM private.crm_board_views WHERE id=p_view AND board_id=p_board AND user_id=v_actor AND active FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Saved view access denied' USING errcode='42501'; END IF;
 IF p_revision IS DISTINCT FROM v_row.revision THEN RAISE EXCEPTION 'Saved view changed' USING errcode='40001'; END IF;
 UPDATE private.crm_board_views SET active=false,revision=revision+1,updated_at=now() WHERE id=p_view;
 RETURN jsonb_build_object('id',p_view,'archived',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_view_archive(text,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_view_archive(text,uuid,uuid,bigint) TO service_role;
