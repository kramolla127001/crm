-- E3: canonical boards are views over requests, not another request store.
-- No seed grants or data. No dependency on legacy board tables.
CREATE TABLE private.crm_boards (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 active boolean NOT NULL DEFAULT true,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE private.crm_board_columns (
 board_id uuid NOT NULL REFERENCES private.crm_boards(id),
 id uuid NOT NULL DEFAULT gen_random_uuid(),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 position integer NOT NULL CHECK(position BETWEEN 0 AND 23),
 PRIMARY KEY(board_id,id), UNIQUE(board_id,position)
);
CREATE TABLE private.crm_board_stage_map (
 board_id uuid NOT NULL,
 column_id uuid NOT NULL,
 stage_id uuid NOT NULL REFERENCES private.crm_process_stages(id),
 PRIMARY KEY(board_id,stage_id),
 FOREIGN KEY(board_id,column_id) REFERENCES private.crm_board_columns(board_id,id)
);
CREATE INDEX crm_board_stage_column ON private.crm_board_stage_map(board_id,column_id,stage_id);
CREATE TABLE private.crm_board_role_grants (
 board_id uuid NOT NULL REFERENCES private.crm_boards(id),
 role_slug text NOT NULL REFERENCES public.app_roles(slug) ON DELETE CASCADE,
 PRIMARY KEY(board_id,role_slug)
);
ALTER TABLE private.crm_boards ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_columns ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_stage_map ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_role_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_boards,private.crm_board_columns,private.crm_board_stage_map,private.crm_board_role_grants FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_board_config(p_board uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('id',b.id,'name',b.name,'active',b.active,
 'allowed_roles',coalesce((SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug) FROM private.crm_board_role_grants g WHERE g.board_id=b.id),'[]'::jsonb),
 'columns',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,
 'stage_ids',coalesce((SELECT jsonb_agg(m.stage_id ORDER BY m.stage_id) FROM private.crm_board_stage_map m WHERE m.board_id=b.id AND m.column_id=c.id),'[]'::jsonb))
 ORDER BY c.position) FROM private.crm_board_columns c WHERE c.board_id=b.id),'[]'::jsonb))
 FROM private.crm_boards b WHERE b.id=p_board;
$f$;
REVOKE ALL ON FUNCTION private.crm_board_config(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_board_visible(p_token text,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM private.crm_boards b JOIN public.profiles p ON p.id=private.local_actor(p_token)
 WHERE b.id=p_board AND ((p.role='superuser' AND EXISTS(SELECT 1 FROM private.e1_admin_state a WHERE a.singleton AND a.owner_id=p.id))
 OR (b.active AND EXISTS(SELECT 1 FROM private.crm_board_role_grants g WHERE g.board_id=b.id AND g.role_slug=p.role))));
$f$;
REVOKE ALL ON FUNCTION private.crm_board_visible(text,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Owner-only configuration, optimistic revision, whole snapshot replacement.
-- Stage IDs are immutable/version-specific; a stage can belong to one column
-- of a particular board, but different boards may group it differently.
CREATE FUNCTION public.local_crm_board_save(p_token text,p_expected_revision bigint,p_board uuid,p_name text,p_active boolean,p_columns jsonb,p_roles text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_id uuid:=p_board; v_old jsonb; v_new jsonb; v_revision bigint; v_col jsonb; v_stage jsonb; v_colid uuid; v_pos integer:=0; v_count integer:=0; v_name text:=btrim(p_name);
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 1 AND 120 OR p_active IS NULL
 OR p_columns IS NULL OR jsonb_typeof(p_columns)<>'array' OR octet_length(p_columns::text)>262144
 OR p_roles IS NULL OR cardinality(p_roles)>256 OR array_position(p_roles,NULL) IS NOT NULL
 THEN RAISE EXCEPTION 'Invalid board definition' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_columns) NOT BETWEEN 1 AND 24
 THEN RAISE EXCEPTION 'Invalid board column count' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_roles) x(slug) WHERE NOT EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=x.slug AND r.active AND NOT r.is_system AND r.slug NOT IN ('superuser','pending')))
 THEN RAISE EXCEPTION 'Invalid board role' USING errcode='22023'; END IF;
 IF v_id IS NULL THEN
  INSERT INTO private.crm_boards(name,active) VALUES(v_name,p_active) RETURNING id INTO v_id;
  v_old:='null'::jsonb;
 ELSE
  v_old:=private.crm_board_config(v_id);
  IF v_old IS NULL THEN RAISE EXCEPTION 'Unknown board' USING errcode='22023'; END IF;
  UPDATE private.crm_boards SET name=v_name,active=p_active WHERE id=v_id;
  DELETE FROM private.crm_board_stage_map WHERE board_id=v_id;
  DELETE FROM private.crm_board_columns WHERE board_id=v_id;
  DELETE FROM private.crm_board_role_grants WHERE board_id=v_id;
 END IF;
 FOR v_col IN SELECT value FROM jsonb_array_elements(p_columns) LOOP
  IF jsonb_typeof(v_col)<>'object' OR NOT (v_col ?& ARRAY['id','name','stage_ids']) OR (v_col-ARRAY['id','name','stage_ids'])<>'{}'::jsonb
  OR jsonb_typeof(v_col->'id')<>'string' OR jsonb_typeof(v_col->'name')<>'string' OR jsonb_typeof(v_col->'stage_ids')<>'array'
  OR length(btrim(v_col->>'name')) NOT BETWEEN 1 AND 120
  THEN RAISE EXCEPTION 'Invalid board column' USING errcode='22023'; END IF;
  v_colid:=(v_col->>'id')::uuid;
  INSERT INTO private.crm_board_columns(board_id,id,name,position) VALUES(v_id,v_colid,btrim(v_col->>'name'),v_pos);
  v_pos:=v_pos+1;
  v_count:=v_count+jsonb_array_length(v_col->'stage_ids');
  IF v_count>512 THEN RAISE EXCEPTION 'Board stage limit' USING errcode='22023'; END IF;
  FOR v_stage IN SELECT value FROM jsonb_array_elements(v_col->'stage_ids') LOOP
   IF jsonb_typeof(v_stage)<>'string' OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=(v_stage#>>'{}')::uuid AND v.published_at IS NOT NULL)
   THEN RAISE EXCEPTION 'Board stage must be published' USING errcode='22023'; END IF;
   INSERT INTO private.crm_board_stage_map(board_id,column_id,stage_id) VALUES(v_id,v_colid,(v_stage#>>'{}')::uuid);
  END LOOP;
 END LOOP;
 INSERT INTO private.crm_board_role_grants(board_id,role_slug) SELECT DISTINCT v_id,x FROM unnest(p_roles) x;
 v_new:=private.crm_board_config(v_id);
 v_revision:=private.e1_admin_record(v_actor,'board.save',v_id::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_save(text,bigint,uuid,text,boolean,jsonb,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_save(text,bigint,uuid,text,boolean,jsonb,text[]) TO service_role;

CREATE FUNCTION public.local_crm_board_list(p_token text,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_items jsonb; v_next integer; v_revision bigint;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid board page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'name',q.name,'active',q.active) ORDER BY q.name,q.id),'[]'::jsonb) INTO v_items
 FROM (SELECT b.id,b.name,b.active FROM private.crm_boards b WHERE private.crm_board_visible(p_token,b.id) ORDER BY b.name,b.id LIMIT p_limit+1 OFFSET p_offset) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 SELECT a.revision INTO v_revision FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id AND p.role='superuser' WHERE a.singleton AND a.owner_id=private.local_actor(p_token);
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next)||CASE WHEN FOUND THEN jsonb_build_object('configuration_revision',v_revision::text) ELSE '{}'::jsonb END;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_list(text,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_list(text,integer,integer) TO service_role;

-- Owner gets complete configuration; ordinary viewers see column labels only.
CREATE FUNCTION public.local_crm_board_get(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_result jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 SELECT a.revision INTO v_revision FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id AND p.role='superuser' WHERE a.singleton AND a.owner_id=v_actor;
 IF FOUND THEN RETURN private.crm_board_config(p_board)||jsonb_build_object('configuration_revision',v_revision::text); END IF;
 SELECT jsonb_build_object('id',b.id,'name',b.name,'active',b.active,'columns',
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name) ORDER BY c.position) FROM private.crm_board_columns c WHERE c.board_id=b.id),'[]'::jsonb))
 INTO v_result FROM private.crm_boards b WHERE b.id=p_board;
 RETURN v_result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_get(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_get(text,uuid) TO service_role;

-- Every card is authorized independently, including owner requests.
-- No global totals or hidden counts; pagination operates on visible cards.
CREATE FUNCTION public.local_crm_board_cards(p_token text,p_board uuid,p_column uuid,p_limit integer,p_before bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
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
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_cards(text,uuid,uuid,integer,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_cards(text,uuid,uuid,integer,bigint) TO service_role;
