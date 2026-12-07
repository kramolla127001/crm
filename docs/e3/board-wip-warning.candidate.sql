-- Informational thresholds belong to the board presentation only.
-- They never participate in hard workflow capacity enforcement.
ALTER TABLE private.crm_board_columns ADD COLUMN wip_warning_limit integer
 CHECK(wip_warning_limit IS NULL OR wip_warning_limit BETWEEN 1 AND 1000000);

CREATE FUNCTION private.crm_board_warning_config(p_board uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_object_agg(id::text,wip_warning_limit) FILTER(WHERE wip_warning_limit IS NOT NULL),'{}'::jsonb)
 FROM private.crm_board_columns WHERE board_id=p_board
$f$;
REVOKE ALL ON FUNCTION private.crm_board_warning_config(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Warn based only on the viewer's authorized, nonterminal cards, across all
-- pages and filters. Never expose global or hidden occupancy in this API.
CREATE FUNCTION public.local_crm_board_wip_warnings(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_board jsonb; v_items jsonb;
BEGIN
 v_board:=public.local_crm_board_get(p_token,p_board);
 SELECT coalesce(jsonb_agg(jsonb_build_object('column_id',c.id,'warning_limit',c.wip_warning_limit,
 'visible_active_count',CASE WHEN c.wip_warning_limit IS NOT NULL THEN q.n::text ELSE NULL END,
 'warning',c.wip_warning_limit IS NOT NULL AND q.n>=c.wip_warning_limit) ORDER BY c.position),'[]'::jsonb)
 INTO v_items FROM private.crm_board_columns c
 LEFT JOIN LATERAL (
 SELECT count(*) n FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id AND NOT s.is_terminal
 WHERE c.wip_warning_limit IS NOT NULL AND m.board_id=c.board_id AND m.column_id=c.id
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ) q ON true WHERE c.board_id=p_board;
 RETURN jsonb_build_object('items',v_items)||
 CASE WHEN v_board ? 'configuration_revision' THEN jsonb_build_object('configuration_revision',v_board->>'configuration_revision') ELSE '{}'::jsonb END;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_wip_warnings(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_wip_warnings(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_board_wip_warning_set(p_token text,p_expected_revision bigint,p_board uuid,p_column uuid,p_limit integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old integer; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_limit IS NOT NULL AND p_limit NOT BETWEEN 1 AND 1000000 THEN RAISE EXCEPTION 'Invalid warning limit' USING errcode='22023'; END IF;
 SELECT wip_warning_limit INTO v_old FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board column' USING errcode='22023'; END IF;
 IF v_old IS DISTINCT FROM p_limit THEN
  UPDATE private.crm_board_columns SET wip_warning_limit=p_limit WHERE board_id=p_board AND id=p_column;
  v_revision:=private.e1_admin_record(v_actor,'board.wip.warning.set',p_board::text||':'||p_column::text,jsonb_build_object('warning_limit',v_old),jsonb_build_object('warning_limit',p_limit));
 ELSE v_revision:=p_expected_revision; END IF;
 RETURN jsonb_build_object('column_id',p_column,'warning_limit',p_limit,'configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_wip_warning_set(text,bigint,uuid,uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_wip_warning_set(text,bigint,uuid,uuid,integer) TO service_role;

-- Preserve retained column UUID thresholds across existing snapshot replacement.
-- Removed columns lose their settings; before/after values are audited.
CREATE OR REPLACE FUNCTION public.local_crm_board_save(p_token text,p_expected_revision bigint,p_board uuid,p_name text,p_active boolean,p_columns jsonb,p_roles text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_id uuid:=p_board; v_old jsonb; v_new jsonb; v_revision bigint; v_col jsonb; v_stage jsonb; v_colid uuid; v_pos integer:=0; v_count integer:=0; v_name text:=btrim(p_name); v_old_limits jsonb:='{}'::jsonb; v_new_limits jsonb;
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
  v_old_limits:=private.crm_board_warning_config(v_id);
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
  INSERT INTO private.crm_board_columns(board_id,id,name,position,wip_warning_limit) VALUES(v_id,v_colid,btrim(v_col->>'name'),v_pos,(v_old_limits->>v_colid::text)::integer);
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
 v_new_limits:=private.crm_board_warning_config(v_id);
 v_revision:=private.e1_admin_record(v_actor,'board.save',v_id::text,
 CASE WHEN v_old='null'::jsonb THEN v_old ELSE v_old||jsonb_build_object('wip_warning_limits',v_old_limits) END,
 v_new||jsonb_build_object('wip_warning_limits',v_new_limits));
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_save(text,bigint,uuid,text,boolean,jsonb,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_save(text,bigint,uuid,text,boolean,jsonb,text[]) TO service_role;


-- Owner-only paged capacity configuration; no occupancy or audit details.
CREATE FUNCTION public.local_crm_wip_rules(p_token text,p_process uuid,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_items jsonb; v_next integer;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT a.revision INTO v_revision FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id AND p.role='superuser' WHERE a.singleton AND a.owner_id=v_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owner access required' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Invalid rule page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(private.crm_wip_rule_config(q.id) ORDER BY q.name,q.id),'[]'::jsonb) INTO v_items
 FROM (SELECT id,name FROM private.crm_wip_rules WHERE p_process IS NULL OR process_id=p_process ORDER BY name,id LIMIT p_limit+1 OFFSET p_offset) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_wip_rules(text,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_wip_rules(text,uuid,integer,integer) TO service_role;
