-- Restrictive board audience, never an additional request permission.
CREATE TABLE private.crm_board_audience (
 board_id uuid PRIMARY KEY REFERENCES private.crm_boards(id),
 team_id uuid REFERENCES private.e1_teams(id),
 employee_id uuid REFERENCES public.profiles(id),
 CHECK ((team_id IS NULL) <> (employee_id IS NULL))
);
ALTER TABLE private.crm_board_audience ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_board_audience FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_board_visible(p_token text,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM private.crm_boards b JOIN public.profiles p ON p.id=private.local_actor(p_token)
 WHERE b.id=p_board AND ((p.role='superuser' AND EXISTS(SELECT 1 FROM private.e1_admin_state a WHERE a.singleton AND a.owner_id=p.id))
 OR (b.active AND EXISTS(SELECT 1 FROM private.crm_board_role_grants g WHERE g.board_id=b.id AND g.role_slug=p.role)
 AND (NOT EXISTS(SELECT 1 FROM private.crm_board_audience a WHERE a.board_id=b.id)
 OR EXISTS(SELECT 1 FROM private.crm_board_audience a WHERE a.board_id=b.id AND
 (a.employee_id=p.id OR EXISTS(SELECT 1 FROM private.e1_team_members m
 JOIN private.e1_teams t ON t.id=m.team_id AND t.active
 JOIN private.e1_departments d ON d.id=t.department_id AND d.active
 WHERE m.team_id=a.team_id AND m.user_id=p.id AND m.active))))))));
$f$;
REVOKE ALL ON FUNCTION private.crm_board_visible(text,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_board_audience(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint; v_config jsonb;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board) THEN RAISE EXCEPTION 'Unknown board' USING errcode='22023'; END IF;
 SELECT jsonb_build_object('team_id',team_id,'employee_id',employee_id) INTO v_config FROM private.crm_board_audience WHERE board_id=p_board;
 RETURN coalesce(v_config,jsonb_build_object('team_id',null,'employee_id',null))||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_audience(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_audience(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_board_audience_set(p_token text,p_board uuid,p_revision bigint,p_team uuid,p_employee uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old jsonb; v_new jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_revision);
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board) OR (p_team IS NOT NULL AND p_employee IS NOT NULL)
 OR (p_team IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.id=p_team AND t.active))
 OR (p_employee IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system WHERE p.id=p_employee AND p.active AND p.role NOT IN ('superuser','pending')))
 THEN RAISE EXCEPTION 'Invalid audience' USING errcode='22023'; END IF;
 SELECT jsonb_build_object('team_id',team_id,'employee_id',employee_id) INTO v_old FROM private.crm_board_audience WHERE board_id=p_board;
 v_old:=coalesce(v_old,jsonb_build_object('team_id',null,'employee_id',null));
 v_new:=jsonb_build_object('team_id',p_team,'employee_id',p_employee);
 IF v_old IS DISTINCT FROM v_new THEN
  IF p_team IS NULL AND p_employee IS NULL THEN DELETE FROM private.crm_board_audience WHERE board_id=p_board;
  ELSE INSERT INTO private.crm_board_audience(board_id,team_id,employee_id) VALUES(p_board,p_team,p_employee) ON CONFLICT(board_id) DO UPDATE SET team_id=excluded.team_id,employee_id=excluded.employee_id; END IF;
  v_revision:=private.e1_admin_record(v_actor,'board.audience.set',p_board::text,v_old,v_new);
 ELSE v_revision:=p_revision; END IF;
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_audience_set(text,uuid,bigint,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_audience_set(text,uuid,bigint,uuid,uuid) TO service_role;

-- Shared templates contain preferences only; never promote private views implicitly.
CREATE TABLE private.crm_board_shared_views (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 board_id uuid NOT NULL REFERENCES private.crm_boards(id),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 search text NOT NULL DEFAULT '' CHECK(length(search)<=120),
 terminal boolean,
 card_fields text[] CHECK(card_fields IS NULL OR (card_fields <@ ARRAY['number','process_name','stage_name','terminal']::text[] AND array_position(card_fields,NULL) IS NULL AND cardinality(card_fields)<=4)),
 active boolean NOT NULL DEFAULT true,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX crm_board_shared_views_active_name ON private.crm_board_shared_views(board_id,lower(name)) WHERE active;
ALTER TABLE private.crm_board_shared_views ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_board_shared_views FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.local_crm_board_shared_views(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_items jsonb; v_manage boolean;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 SELECT EXISTS(SELECT 1 FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id AND p.role='superuser' WHERE a.singleton AND a.owner_id=v_actor) INTO v_manage;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text) ORDER BY lower(name),id),'[]'::jsonb) INTO v_items FROM private.crm_board_shared_views WHERE board_id=p_board AND active;
 RETURN jsonb_build_object('items',v_items,'can_manage',v_manage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_shared_views(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_shared_views(text,uuid) TO service_role;
CREATE FUNCTION public.local_crm_board_shared_view_save(p_token text,p_board uuid,p_view uuid,p_revision bigint,p_name text,p_search text,p_terminal boolean,p_fields text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_config_revision bigint; v_row private.crm_board_shared_views%ROWTYPE; v_old jsonb; v_name text:=btrim(p_name); v_search text:=btrim(coalesce(p_search,'')); v_fields text[];
BEGIN
 SELECT revision INTO v_config_revision FROM private.e1_admin_state WHERE singleton FOR UPDATE;
 v_actor:=private.e1_admin_guard(p_token,v_config_revision);
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 1 AND 120 OR length(v_search)>120 OR (p_view IS NULL)<>(p_revision IS NULL)
 OR (p_fields IS NOT NULL AND (cardinality(p_fields)>4 OR array_position(p_fields,NULL) IS NOT NULL OR NOT(p_fields <@ ARRAY['number','process_name','stage_name','terminal']::text[]) OR cardinality(p_fields)<>(SELECT count(DISTINCT x) FROM unnest(p_fields) x)))
 THEN RAISE EXCEPTION 'Invalid shared view' USING errcode='22023'; END IF;
 IF p_fields IS NOT NULL THEN SELECT coalesce(array_agg(x ORDER BY ord),ARRAY[]::text[]) INTO v_fields FROM unnest(ARRAY['number','process_name','stage_name','terminal']::text[]) WITH ORDINALITY AS f(x,ord) WHERE x=ANY(p_fields); END IF;
 IF p_view IS NULL THEN
  IF (SELECT count(*) FROM private.crm_board_shared_views WHERE board_id=p_board AND active)>=20 THEN RAISE EXCEPTION 'Shared view limit' USING errcode='22023'; END IF;
  INSERT INTO private.crm_board_shared_views(board_id,name,search,terminal,card_fields) VALUES(p_board,v_name,v_search,p_terminal,v_fields) RETURNING * INTO v_row;
  PERFORM private.e1_admin_record(v_actor,'board.shared_view.save',v_row.id::text,'null'::jsonb,to_jsonb(v_row));
 ELSE
  SELECT * INTO v_row FROM private.crm_board_shared_views WHERE id=p_view AND board_id=p_board AND active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Shared view access denied' USING errcode='42501'; END IF;
  IF v_row.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Shared view changed' USING errcode='40001'; END IF;
  IF (v_row.name,v_row.search,v_row.terminal,v_row.card_fields) IS DISTINCT FROM (v_name,v_search,p_terminal,v_fields) THEN
   v_old:=to_jsonb(v_row);
   UPDATE private.crm_board_shared_views SET name=v_name,search=v_search,terminal=p_terminal,card_fields=v_fields,revision=revision+1,updated_at=now() WHERE id=p_view RETURNING * INTO v_row;
   PERFORM private.e1_admin_record(v_actor,'board.shared_view.save',v_row.id::text,v_old,to_jsonb(v_row));
  END IF;
 END IF;
 RETURN jsonb_build_object('id',v_row.id,'name',v_row.name,'search',v_row.search,'terminal',v_row.terminal,'card_fields',v_row.card_fields,'revision',v_row.revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_shared_view_save(text,uuid,uuid,bigint,text,text,boolean,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_shared_view_save(text,uuid,uuid,bigint,text,text,boolean,text[]) TO service_role;
CREATE FUNCTION public.local_crm_board_shared_view_archive(p_token text,p_board uuid,p_view uuid,p_revision bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_config_revision bigint; v_row private.crm_board_shared_views%ROWTYPE; v_old jsonb;
BEGIN
 SELECT revision INTO v_config_revision FROM private.e1_admin_state WHERE singleton FOR UPDATE;
 v_actor:=private.e1_admin_guard(p_token,v_config_revision);
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 SELECT * INTO v_row FROM private.crm_board_shared_views WHERE id=p_view AND board_id=p_board AND active FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Shared view access denied' USING errcode='42501'; END IF;
 IF p_revision IS DISTINCT FROM v_row.revision THEN RAISE EXCEPTION 'Shared view changed' USING errcode='40001'; END IF;
 v_old:=to_jsonb(v_row);
 UPDATE private.crm_board_shared_views SET active=false,revision=revision+1,updated_at=now() WHERE id=p_view RETURNING * INTO v_row;
 PERFORM private.e1_admin_record(v_actor,'board.shared_view.archive',p_view::text,v_old,to_jsonb(v_row));
 RETURN jsonb_build_object('id',p_view,'archived',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_shared_view_archive(text,uuid,uuid,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_shared_view_archive(text,uuid,uuid,bigint) TO service_role;
