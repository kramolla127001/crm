-- E3.6 stage responsibility and employee WIP, isolated candidate.
-- One optional current-stage responsible employee; participants retain their
-- existing access semantics. No automatic assignment and no default rules.
ALTER TABLE private.crm_requests ADD COLUMN stage_responsible_id uuid;
ALTER TABLE private.crm_requests ADD CONSTRAINT crm_stage_responsible_participant
 FOREIGN KEY(id,stage_responsible_id) REFERENCES private.crm_request_participants(request_id,user_id);
CREATE INDEX crm_requests_stage_responsible ON private.crm_requests(process_id,stage_responsible_id,stage_id) WHERE stage_responsible_id IS NOT NULL;

ALTER TABLE private.crm_wip_rules ADD COLUMN employee_id uuid REFERENCES public.profiles(id);
ALTER TABLE private.crm_wip_rules DROP CONSTRAINT crm_wip_rules_scope_check;
ALTER TABLE private.crm_wip_rules DROP CONSTRAINT crm_wip_rules_check;
ALTER TABLE private.crm_wip_rules ADD CONSTRAINT crm_wip_rules_scope_check CHECK(scope IN ('global','department','team','employee'));
ALTER TABLE private.crm_wip_rules ADD CONSTRAINT crm_wip_rules_scope_target_check CHECK(
 (scope='global' AND department_id IS NULL AND team_id IS NULL AND employee_id IS NULL)
 OR (scope='department' AND department_id IS NOT NULL AND team_id IS NULL AND employee_id IS NULL)
 OR (scope='team' AND department_id IS NULL AND team_id IS NOT NULL AND employee_id IS NULL)
 OR (scope='employee' AND department_id IS NULL AND team_id IS NULL AND employee_id IS NOT NULL));

CREATE FUNCTION private.crm_stage_responsible_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF NEW.stage_responsible_id IS NOT NULL AND EXISTS(
 SELECT 1 FROM private.crm_process_stages s WHERE s.id=NEW.stage_id AND s.version_id=NEW.version_id AND s.is_terminal)
 THEN RAISE EXCEPTION 'Terminal stage cannot have a responsible employee' USING errcode='22023'; END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_stage_responsible_guard() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_stage_responsible_nonterminal BEFORE INSERT OR UPDATE OF stage_id,stage_responsible_id ON private.crm_requests
 FOR EACH ROW EXECUTE FUNCTION private.crm_stage_responsible_guard();

CREATE OR REPLACE FUNCTION private.crm_wip_rule_config(p_rule uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('id',r.id,'process_id',r.process_id,'name',r.name,'scope',r.scope,
 'department_id',r.department_id,'team_id',r.team_id,'employee_id',r.employee_id,'capacity',r.capacity,'active',r.active,
 'stage_ids',coalesce((SELECT jsonb_agg(s.stage_id ORDER BY s.stage_id) FROM private.crm_wip_rule_stages s WHERE s.rule_id=r.id),'[]'::jsonb))
 FROM private.crm_wip_rules r WHERE r.id=p_rule
$f$;
REVOKE ALL ON FUNCTION private.crm_wip_rule_config(uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_wip_rule_save_scoped(p_token text,p_expected_revision bigint,p_rule uuid,p_process uuid,p_name text,p_scope text,p_department uuid,p_team uuid,p_capacity integer,p_active boolean,p_stages uuid[],p_employee uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_id uuid:=p_rule; v_old jsonb; v_new jsonb; v_revision bigint; v_name text:=btrim(p_name);
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 -- An existing rule may always be switched off without changing its
 -- geometry, even when its target or process is no longer active.
 -- Do not relax validation for new rules, activation or other edits.
 IF p_active IS FALSE AND v_id IS NOT NULL THEN
  v_old:=private.crm_wip_rule_config(v_id);
  IF v_old IS NOT NULL AND (v_old-'active')=jsonb_build_object(
   'id',v_id,'process_id',p_process,'name',v_name,'scope',p_scope,
   'department_id',p_department,'team_id',p_team,'employee_id',p_employee,
   'capacity',p_capacity,'stage_ids',(SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM unnest(p_stages) x))
   AND p_stages IS NOT NULL THEN
   IF (v_old->>'active')::boolean THEN
    UPDATE private.crm_wip_rules SET active=false WHERE id=v_id;
    v_new:=private.crm_wip_rule_config(v_id);
    v_revision:=private.e1_admin_record(v_actor,'wip.rule.save',v_id::text,v_old,v_new);
   ELSE
    v_new:=v_old;v_revision:=p_expected_revision;
   END IF;
   RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
  END IF;
 END IF;
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 1 AND 120 OR p_active IS NULL OR p_capacity IS NULL OR p_capacity NOT BETWEEN 1 AND 1000000
 OR p_scope IS NULL OR p_scope NOT IN ('global','department','team','employee')
 OR NOT EXISTS(SELECT 1 FROM private.e1_processes WHERE id=p_process AND active)
 OR NOT ((p_scope='global' AND p_department IS NULL AND p_team IS NULL AND p_employee IS NULL)
 OR (p_scope='department' AND p_employee IS NULL AND p_team IS NULL AND EXISTS(SELECT 1 FROM private.e1_departments WHERE id=p_department AND active))
 OR (p_scope='team' AND p_employee IS NULL AND p_department IS NULL AND EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.id=p_team AND t.active))
 OR (p_scope='employee' AND p_department IS NULL AND p_team IS NULL AND EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system WHERE p.id=p_employee AND p.active AND p.role NOT IN ('superuser','pending'))))
 OR p_stages IS NULL OR cardinality(p_stages) NOT BETWEEN 1 AND 512 OR array_position(p_stages,NULL) IS NOT NULL
 OR cardinality(p_stages)<>(SELECT count(DISTINCT x) FROM unnest(p_stages) x)
 OR EXISTS(SELECT 1 FROM unnest(p_stages) x WHERE NOT EXISTS(
 SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id
 WHERE s.id=x AND v.process_id=p_process AND v.published_at IS NOT NULL AND NOT s.is_terminal))
 THEN RAISE EXCEPTION 'Invalid capacity rule' USING errcode='22023'; END IF;
 IF v_id IS NULL THEN
  INSERT INTO private.crm_wip_rules(process_id,name,scope,department_id,team_id,employee_id,capacity,active)
  VALUES(p_process,v_name,p_scope,p_department,p_team,p_employee,p_capacity,p_active) RETURNING id INTO v_id;
  v_old:='null'::jsonb;
 ELSE
  v_old:=private.crm_wip_rule_config(v_id);
  IF v_old IS NULL OR v_old->>'process_id' IS DISTINCT FROM p_process::text THEN RAISE EXCEPTION 'Unknown capacity rule' USING errcode='22023'; END IF;
  UPDATE private.crm_wip_rules SET name=v_name,scope=p_scope,department_id=p_department,team_id=p_team,employee_id=p_employee,capacity=p_capacity,active=p_active WHERE id=v_id;
  DELETE FROM private.crm_wip_rule_stages WHERE rule_id=v_id;
 END IF;
 INSERT INTO private.crm_wip_rule_stages(rule_id,stage_id) SELECT v_id,x FROM unnest(p_stages) x;
 v_new:=private.crm_wip_rule_config(v_id);
 IF v_new IS DISTINCT FROM v_old THEN v_revision:=private.e1_admin_record(v_actor,'wip.rule.save',v_id::text,v_old,v_new);
 ELSE v_revision:=p_expected_revision; END IF;
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_wip_rule_save_scoped(text,bigint,uuid,uuid,text,text,uuid,uuid,integer,boolean,uuid[],uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.local_crm_wip_rule_save(p_token text,p_expected_revision bigint,p_rule uuid,p_process uuid,p_name text,p_scope text,p_department uuid,p_team uuid,p_capacity integer,p_active boolean,p_stages uuid[])
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_wip_rule_save_scoped(p_token,p_expected_revision,p_rule,p_process,p_name,p_scope,p_department,p_team,p_capacity,p_active,p_stages,NULL::uuid) $f$;
CREATE FUNCTION public.local_crm_wip_employee_rule_save(p_token text,p_expected_revision bigint,p_rule uuid,p_process uuid,p_name text,p_employee uuid,p_capacity integer,p_active boolean,p_stages uuid[])
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_wip_rule_save_scoped(p_token,p_expected_revision,p_rule,p_process,p_name,'employee',NULL::uuid,NULL::uuid,p_capacity,p_active,p_stages,p_employee) $f$;
REVOKE ALL ON FUNCTION public.local_crm_wip_employee_rule_save(text,bigint,uuid,uuid,text,uuid,integer,boolean,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_wip_employee_rule_save(text,bigint,uuid,uuid,text,uuid,integer,boolean,uuid[]) TO service_role;
CREATE FUNCTION private.crm_wip_check_entry_scoped(p_token text,p_request uuid,p_previous_stage uuid,p_previous_responsible uuid,p_reason text)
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
 AND (w.scope='global' OR (w.scope='department' AND w.department_id=q.department_id) OR (w.scope='team' AND w.team_id=q.team_id) OR (w.scope='employee' AND w.employee_id=q.stage_responsible_id))
 AND NOT EXISTS(SELECT 1 FROM private.crm_wip_rule_stages prev WHERE prev.rule_id=w.id AND prev.stage_id=p_previous_stage AND (w.scope<>'employee' OR w.employee_id=p_previous_responsible))
 ORDER BY w.id
 LOOP
  UPDATE private.crm_wip_rules SET lock_epoch=lock_epoch+1 WHERE id=v_rule RETURNING * INTO STRICT r;
  SELECT count(*) INTO v_count FROM private.crm_requests x
  JOIN private.crm_wip_rule_stages s ON s.stage_id=x.stage_id AND s.rule_id=r.id
  JOIN private.crm_process_stages st ON st.id=x.stage_id AND st.version_id=x.version_id AND NOT st.is_terminal
  WHERE x.process_id=r.process_id AND (r.scope='global' OR (r.scope='department' AND x.department_id=r.department_id) OR (r.scope='team' AND x.team_id=r.team_id) OR (r.scope='employee' AND x.stage_responsible_id=r.employee_id));
  IF v_count>r.capacity THEN
   IF v_reason IS NULL THEN RAISE EXCEPTION 'Capacity limit reached' USING errcode='P0001',DETAIL='CRM_WIP_LIMIT'; END IF;
   INSERT INTO private.crm_wip_override_audit(request_id,request_revision,rule_id,actor_id,reason,capacity,occupancy_after)
   VALUES(q.id,q.revision,r.id,v_actor,v_reason,r.capacity,v_count);
  END IF;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_wip_check_entry_scoped(text,uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION private.crm_wip_check_entry(p_token text,p_request uuid,p_previous_stage uuid,p_reason text)
RETURNS void LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_wip_check_entry_scoped(p_token,p_request,p_previous_stage,NULL::uuid,p_reason) $f$;

-- Assignment never implicitly grants participant access. Caller needs existing
-- scoped view + assign rights; target must already be an eligible participant.
CREATE FUNCTION private.crm_validate_stage_responsible(p_token text,p_request uuid,p_stage uuid,p_employee uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE v_role text;
BEGIN
 IF p_employee IS NOT NULL THEN
  IF NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
  OR NOT private.crm_has_request_permission(p_token,'tasks.assign',p_request)
  OR NOT EXISTS(SELECT 1 FROM private.crm_request_participants x WHERE x.request_id=p_request AND x.user_id=p_employee)
  THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
  -- E1 configuration and request locks are already held by the caller.
  -- Legacy account/profile mutations do not all use the same lock order.
  -- Compatible shared row locks permit concurrent assignments; NOWAIT
  -- rejects a competing write instead of introducing a lock-order deadlock.
  BEGIN
   PERFORM 1 FROM public.app_users WHERE id=p_employee FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
   SELECT role INTO v_role FROM public.profiles WHERE id=p_employee FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
   PERFORM 1 FROM public.app_roles WHERE slug=v_role FOR SHARE NOWAIT;
   IF NOT FOUND THEN RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501'; END IF;
  EXCEPTION WHEN lock_not_available THEN
   RAISE EXCEPTION 'Employee eligibility changed; refresh and retry' USING errcode='40001';
  END;
  -- Re-evaluate only after acquiring locks. Read-time membership is serialized
  -- by the E1 guard; status/role/account writers now conflict with row locks.
  IF NOT private.crm_participant_eligible(p_request,p_employee) THEN
   RAISE EXCEPTION 'Responsible employee assignment denied' USING errcode='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=p_stage AND s.version_id=q.version_id AND NOT s.is_terminal WHERE q.id=p_request)
  THEN RAISE EXCEPTION 'Invalid responsible stage' USING errcode='22023'; END IF;
 END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_stage_responsible(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_request_responsible_set(p_token text,p_request uuid,p_expected_revision bigint,p_employee uuid,p_wip_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; v_actor uuid; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_has_request_permission(p_token,'tasks.assign',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id AND v.published_at IS NOT NULL WHERE s.id=q.stage_id AND s.version_id=q.version_id AND NOT s.is_terminal)
 THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF p_wip_reason IS NOT NULL AND (length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 OR NOT private.crm_has_request_permission(p_token,'requests.wip_override',p_request))
 THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
 PERFORM private.crm_validate_stage_responsible(p_token,p_request,q.stage_id,p_employee);
 IF q.stage_responsible_id IS NOT DISTINCT FROM p_employee THEN
  RETURN jsonb_build_object('id',p_request,'revision',q.revision::text,'stage_responsible_id',p_employee,'changed',false);
 END IF;
 UPDATE private.crm_requests SET stage_responsible_id=p_employee,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 PERFORM private.crm_wip_check_entry_scoped(p_token,p_request,q.stage_id,q.stage_responsible_id,p_wip_reason);
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.stage_responsible.changed',jsonb_build_object('stage_id',q.stage_id,'from_responsible_id',q.stage_responsible_id,'to_responsible_id',p_employee));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_responsible_id',p_employee,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_responsible_set(text,uuid,bigint,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_responsible_set(text,uuid,bigint,uuid,text) TO service_role;
CREATE FUNCTION private.crm_request_handoff_wip(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsible uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 SELECT e.* INTO v_edge FROM private.crm_process_transitions e
 JOIN private.crm_process_versions v ON v.id=e.version_id
 JOIN private.crm_process_stages s ON s.id=e.from_stage_id AND s.version_id=e.version_id
 WHERE e.version_id=v_request.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal
 AND e.from_stage_id=v_request.stage_id AND e.to_stage_id=p_to_stage;
 IF NOT FOUND THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_transition_role_grants g JOIN public.profiles p ON p.role=g.role_slug
 WHERE p.id=v_actor AND g.version_id=v_edge.version_id AND g.from_stage_id=v_edge.from_stage_id AND g.to_stage_id=v_edge.to_stage_id)
 THEN RAISE EXCEPTION 'Transition access denied' USING errcode='42501'; END IF;
 IF v_edge.require_description AND btrim(v_request.description)='' THEN
  RAISE EXCEPTION 'Description required' USING errcode='22023';
 END IF;
 IF v_edge.require_participant AND NOT EXISTS(
 SELECT 1 FROM private.crm_request_participants x JOIN public.profiles p ON p.id=x.user_id
 JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN public.app_users u ON u.id=p.id
 WHERE x.request_id=p_request AND p.active AND NOT u.locked_permanently
 AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN RAISE EXCEPTION 'Active participant required' USING errcode='22023'; END IF;
 IF v_edge.require_confirmation AND p_confirmed IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'Confirmation required' USING errcode='22023';
 END IF;
 PERFORM private.crm_validate_stage_responsible(p_token,p_request,p_to_stage,p_next_responsible);
 UPDATE private.crm_requests SET stage_id=p_to_stage,stage_responsible_id=p_next_responsible,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_id',v_request.stage_responsible_id,'to_responsible_id',p_next_responsible));
 PERFORM private.crm_wip_check_entry_scoped(p_token,p_request,v_request.stage_id,v_request.stage_responsible_id,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_id',p_next_responsible);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_handoff_wip(text,uuid,bigint,uuid,boolean,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
-- Existing transitions release responsibility; explicit handoff can select
-- the same or another eligible participant, atomically with the stage change.
CREATE OR REPLACE FUNCTION private.crm_request_transition_wip(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_handoff_wip(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,NULL::uuid) $f$;
CREATE FUNCTION public.local_crm_request_handoff(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_next_responsible uuid,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_handoff_wip(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsible) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_handoff(text,uuid,bigint,uuid,boolean,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_handoff(text,uuid,bigint,uuid,boolean,uuid,text) TO service_role;
CREATE FUNCTION private.crm_board_handoff_wip(p_token text, p_board uuid, p_request uuid, p_source uuid, p_target uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text,p_next_responsible uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_request private.crm_requests%ROWTYPE;
BEGIN
 -- Same lock order as canonical transition and admin configuration.
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 IF private.crm_lock_mutation_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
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
 RETURN private.crm_request_handoff_wip(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsible);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_board_handoff_wip(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION private.crm_board_move_wip(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_board_handoff_wip(p_token,p_board,p_request,p_source,p_target,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,NULL::uuid) $f$;
CREATE FUNCTION public.local_crm_board_handoff(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_next_responsible uuid,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_board_handoff_wip(p_token,p_board,p_request,p_source,p_target,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsible) $f$;
REVOKE ALL ON FUNCTION public.local_crm_board_handoff(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_handoff(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,uuid,text) TO service_role;
CREATE OR REPLACE FUNCTION public.local_crm_request_participant_set(p_token text,p_request uuid,p_expected_revision bigint,p_user uuid,p_active boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint; v_exists boolean;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_has_request_permission(p_token,'tasks.assign',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_versions v JOIN private.crm_process_stages s ON s.version_id=v.id
 WHERE v.id=v_request.version_id AND s.id=v_request.stage_id AND v.published_at IS NOT NULL AND NOT s.is_terminal)
 THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF p_user IS NULL OR p_active IS NULL THEN RAISE EXCEPTION 'Invalid participant' USING errcode='22023'; END IF;
 IF p_active AND (p_user=v_actor OR NOT private.crm_participant_eligible(p_request,p_user))
 THEN RAISE EXCEPTION 'Participant not eligible' USING errcode='42501'; END IF;
 IF NOT p_active AND v_request.stage_responsible_id=p_user THEN RAISE EXCEPTION 'Clear current stage responsibility before removing participant' USING errcode='55000'; END IF;
 SELECT EXISTS(SELECT 1 FROM private.crm_request_participants WHERE request_id=p_request AND user_id=p_user) INTO v_exists;
 IF v_exists=p_active THEN RETURN jsonb_build_object('id',p_request,'revision',v_request.revision::text,'changed',false); END IF;
 IF p_active THEN INSERT INTO private.crm_request_participants(request_id,user_id) VALUES(p_request,p_user);
 ELSE DELETE FROM private.crm_request_participants WHERE request_id=p_request AND user_id=p_user; END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,CASE WHEN p_active THEN 'request.participant.added' ELSE 'request.participant.removed' END,
 jsonb_build_object('participant_id',p_user));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_participant_set(text,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_participant_set(text,uuid,bigint,uuid,boolean) TO service_role;
CREATE OR REPLACE FUNCTION public.local_crm_request_detail(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_result jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'description',q.description,
 'priority',q.priority,'process_id',q.process_id,'process_name',p.name,'stage_id',q.stage_id,'stage_name',s.name,
 'version_id',q.version_id,'revision',q.revision::text,'terminal',s.is_terminal,
 'stage_responsible_id',q.stage_responsible_id,
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'require_confirmation',e.require_confirmation,
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' ELSE null END) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 JOIN private.crm_transition_role_grants g ON g.version_id=e.version_id AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id
 JOIN public.profiles actor ON actor.id=v_actor AND actor.role=g.role_slug
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id),'[]'::jsonb) ELSE '[]'::jsonb END)
 INTO v_result FROM private.crm_requests q JOIN private.e1_processes p ON p.id=q.process_id
 JOIN private.crm_process_versions v ON v.id=q.version_id
 JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_detail(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_detail(text,uuid) TO service_role;
