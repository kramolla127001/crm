-- E3.6 isolated candidate. No default rules, grants or active hooks.
-- Each rule is independent from board geometry, fixed published stage IDs.
-- Department/team scope targets a specific organizational unit.
INSERT INTO public.app_permissions(key,label,group_name)
VALUES('requests.wip_override','Превышать WIP-лимиты с указанием причины','Заявки')
ON CONFLICT(key) DO NOTHING;

CREATE TABLE private.crm_wip_rules (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 scope text NOT NULL CHECK(scope IN ('global','department','team')),
 department_id uuid REFERENCES private.e1_departments(id),
 team_id uuid REFERENCES private.e1_teams(id),
 capacity integer NOT NULL CHECK(capacity BETWEEN 1 AND 1000000),
 active boolean NOT NULL DEFAULT true,
 lock_epoch bigint NOT NULL DEFAULT 0,
 CHECK((scope='global' AND department_id IS NULL AND team_id IS NULL)
 OR (scope='department' AND department_id IS NOT NULL AND team_id IS NULL)
 OR (scope='team' AND department_id IS NULL AND team_id IS NOT NULL))
);
CREATE TABLE private.crm_wip_rule_stages (
 rule_id uuid NOT NULL REFERENCES private.crm_wip_rules(id),
 stage_id uuid NOT NULL REFERENCES private.crm_process_stages(id),
 PRIMARY KEY(rule_id,stage_id)
);
CREATE INDEX crm_wip_rule_stage_lookup ON private.crm_wip_rule_stages(stage_id,rule_id);
CREATE TABLE private.crm_wip_override_audit (
 request_id uuid NOT NULL REFERENCES private.crm_requests(id),
 request_revision bigint NOT NULL CHECK(request_revision>=0),
 rule_id uuid NOT NULL REFERENCES private.crm_wip_rules(id),
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 1000),
 capacity integer NOT NULL,
 occupancy_after bigint NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(request_id,request_revision,rule_id)
);
ALTER TABLE private.crm_wip_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_wip_rule_stages ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_wip_override_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_wip_rules,private.crm_wip_rule_stages,private.crm_wip_override_audit FROM PUBLIC,anon,authenticated,service_role;

-- Owner config projection deliberately excludes real occupancy and lock epoch.
CREATE FUNCTION private.crm_wip_rule_config(p_rule uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('id',r.id,'process_id',r.process_id,'name',r.name,'scope',r.scope,
 'department_id',r.department_id,'team_id',r.team_id,'capacity',r.capacity,'active',r.active,
 'stage_ids',coalesce((SELECT jsonb_agg(s.stage_id ORDER BY s.stage_id) FROM private.crm_wip_rule_stages s WHERE s.rule_id=r.id),'[]'::jsonb))
 FROM private.crm_wip_rules r WHERE r.id=p_rule
$f$;
REVOKE ALL ON FUNCTION private.crm_wip_rule_config(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_wip_rule_save(p_token text,p_expected_revision bigint,p_rule uuid,p_process uuid,p_name text,p_scope text,p_department uuid,p_team uuid,p_capacity integer,p_active boolean,p_stages uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_id uuid:=p_rule; v_old jsonb; v_new jsonb; v_revision bigint; v_name text:=btrim(p_name);
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 1 AND 120 OR p_active IS NULL OR p_capacity IS NULL OR p_capacity NOT BETWEEN 1 AND 1000000
 OR p_scope IS NULL OR p_scope NOT IN ('global','department','team')
 OR NOT EXISTS(SELECT 1 FROM private.e1_processes WHERE id=p_process AND active)
 OR NOT ((p_scope='global' AND p_department IS NULL AND p_team IS NULL)
 OR (p_scope='department' AND p_team IS NULL AND EXISTS(SELECT 1 FROM private.e1_departments WHERE id=p_department AND active))
 OR (p_scope='team' AND p_department IS NULL AND EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.id=p_team AND t.active)))
 OR p_stages IS NULL OR cardinality(p_stages) NOT BETWEEN 1 AND 512 OR array_position(p_stages,NULL) IS NOT NULL
 OR cardinality(p_stages)<>(SELECT count(DISTINCT x) FROM unnest(p_stages) x)
 OR EXISTS(SELECT 1 FROM unnest(p_stages) x WHERE NOT EXISTS(
 SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id
 WHERE s.id=x AND v.process_id=p_process AND v.published_at IS NOT NULL AND NOT s.is_terminal))
 THEN RAISE EXCEPTION 'Invalid capacity rule' USING errcode='22023'; END IF;
 IF v_id IS NULL THEN
  INSERT INTO private.crm_wip_rules(process_id,name,scope,department_id,team_id,capacity,active)
  VALUES(p_process,v_name,p_scope,p_department,p_team,p_capacity,p_active) RETURNING id INTO v_id;
  v_old:='null'::jsonb;
 ELSE
  v_old:=private.crm_wip_rule_config(v_id);
  IF v_old IS NULL OR v_old->>'process_id' IS DISTINCT FROM p_process::text THEN RAISE EXCEPTION 'Unknown capacity rule' USING errcode='22023'; END IF;
  UPDATE private.crm_wip_rules SET name=v_name,scope=p_scope,department_id=p_department,team_id=p_team,capacity=p_capacity,active=p_active WHERE id=v_id;
  DELETE FROM private.crm_wip_rule_stages WHERE rule_id=v_id;
 END IF;
 INSERT INTO private.crm_wip_rule_stages(rule_id,stage_id) SELECT v_id,x FROM unnest(p_stages) x;
 v_new:=private.crm_wip_rule_config(v_id);
 IF v_new IS DISTINCT FROM v_old THEN v_revision:=private.e1_admin_record(v_actor,'wip.rule.save',v_id::text,v_old,v_new);
 ELSE v_revision:=p_expected_revision; END IF;
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_wip_rule_save(text,bigint,uuid,uuid,text,text,uuid,uuid,integer,boolean,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_wip_rule_save(text,bigint,uuid,uuid,text,text,uuid,uuid,integer,boolean,uuid[]) TO service_role;

-- Caller contract: canonical authorized mutation already happened within the
-- same transaction; admin shared lock acquired before request mutation.
-- The old stage is trusted server state, never a user argument. At this
-- stage only create and stage change with unchanged organizational context.
-- Each positive entrant updates the matching rule row (not merely locks it);
-- next statement counts current occupancy, including own uncommitted request.
-- At stronger isolation levels concurrent updates fail with serialization error.
-- Exits and same-rule moves need no capacity check. No return of counts.
CREATE FUNCTION private.crm_wip_check_entry(p_token text,p_request uuid,p_previous_stage uuid,p_reason text)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; v_actor uuid; v_rule uuid; r private.crm_wip_rules%ROWTYPE; v_count bigint; v_reason text:=regexp_replace(p_reason,'^[[:space:]]+|[[:space:]]+$','','g');
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO STRICT q FROM private.crm_requests WHERE id=p_request;
 IF p_reason IS NOT NULL AND (length(v_reason) NOT BETWEEN 1 AND 1000 OR NOT private.crm_has_request_permission(p_token,'requests.wip_override',p_request))
 THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
 FOR v_rule IN
 SELECT w.id FROM private.crm_wip_rules w JOIN private.crm_wip_rule_stages s ON s.rule_id=w.id
 WHERE w.active AND w.process_id=q.process_id AND s.stage_id=q.stage_id
 AND (w.scope='global' OR (w.scope='department' AND w.department_id=q.department_id) OR (w.scope='team' AND w.team_id=q.team_id))
 AND NOT EXISTS(SELECT 1 FROM private.crm_wip_rule_stages prev WHERE prev.rule_id=w.id AND prev.stage_id=p_previous_stage)
 ORDER BY w.id
 LOOP
  UPDATE private.crm_wip_rules SET lock_epoch=lock_epoch+1 WHERE id=v_rule RETURNING * INTO STRICT r;
  SELECT count(*) INTO v_count FROM private.crm_requests x
  JOIN private.crm_wip_rule_stages s ON s.stage_id=x.stage_id AND s.rule_id=r.id
  JOIN private.crm_process_stages st ON st.id=x.stage_id AND st.version_id=x.version_id AND NOT st.is_terminal
  WHERE x.process_id=r.process_id AND (r.scope='global' OR (r.scope='department' AND x.department_id=r.department_id) OR (r.scope='team' AND x.team_id=r.team_id));
  IF v_count>r.capacity THEN
   IF v_reason IS NULL THEN RAISE EXCEPTION 'Capacity limit reached' USING errcode='P0001',DETAIL='CRM_WIP_LIMIT'; END IF;
   INSERT INTO private.crm_wip_override_audit(request_id,request_revision,rule_id,actor_id,reason,capacity,occupancy_after)
   VALUES(q.id,q.revision,r.id,v_actor,v_reason,r.capacity,v_count);
  END IF;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_wip_check_entry(text,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
