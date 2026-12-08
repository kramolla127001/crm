-- Supersedes single-responsible E3.6 candidate; not deployed.
-- One canonical relation, one WIP unit per responsible, no primary employee.
ALTER TABLE private.crm_process_stages ADD COLUMN responsible_required boolean NOT NULL DEFAULT false;
ALTER TABLE private.crm_process_stages ADD CONSTRAINT crm_stage_required_nonterminal CHECK(NOT (is_terminal AND responsible_required));
CREATE TABLE private.crm_request_responsibles (
 request_id uuid NOT NULL,user_id uuid NOT NULL,
 PRIMARY KEY(request_id,user_id),
 FOREIGN KEY(request_id,user_id) REFERENCES private.crm_request_participants(request_id,user_id)
);
CREATE INDEX crm_request_responsibles_user ON private.crm_request_responsibles(user_id,request_id);
ALTER TABLE private.crm_request_responsibles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_request_responsibles FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO private.crm_request_responsibles(request_id,user_id)
 SELECT id,stage_responsible_id FROM private.crm_requests WHERE stage_responsible_id IS NOT NULL;

CREATE FUNCTION private.crm_responsible_ids(p_request uuid)
RETURNS uuid[] LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT coalesce(array_agg(user_id ORDER BY user_id),ARRAY[]::uuid[]) FROM private.crm_request_responsibles WHERE request_id=p_request $f$;
REVOKE ALL ON FUNCTION private.crm_responsible_ids(uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_normalize_responsibles(p_ids uuid[])
RETURNS uuid[] LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF p_ids IS NULL OR cardinality(p_ids)>100 OR array_position(p_ids,NULL) IS NOT NULL
 OR cardinality(p_ids)<>(SELECT count(DISTINCT x) FROM unnest(p_ids) x) THEN
  RAISE EXCEPTION 'Invalid responsible employee list' USING errcode='22023';
 END IF;
 RETURN ARRAY(SELECT x FROM unnest(p_ids) x ORDER BY x);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_normalize_responsibles(uuid[]) FROM PUBLIC,anon,authenticated,service_role;

-- Deferred invariant: a required stage cannot commit with an empty set;
-- terminal stages cannot commit with any responsible. Account deactivation
-- retains the assignment and marks it for review, not a silent release.
CREATE FUNCTION private.crm_responsible_cardinality_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE qid uuid; required boolean; terminal boolean; n integer;
BEGIN
 IF TG_TABLE_NAME='crm_requests' THEN qid:=NEW.id;
 ELSIF TG_OP='DELETE' THEN qid:=OLD.request_id;
 ELSE qid:=NEW.request_id; END IF;
 SELECT s.responsible_required,s.is_terminal INTO required,terminal FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id WHERE q.id=qid;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT count(*) INTO n FROM private.crm_request_responsibles WHERE request_id=qid;
 IF (required AND n=0) OR (terminal AND n>0) OR n>100 THEN RAISE EXCEPTION 'Invalid stage responsibility cardinality' USING errcode='23514'; END IF;
 RETURN NULL;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_responsible_cardinality_guard() FROM PUBLIC,anon,authenticated,service_role;
CREATE CONSTRAINT TRIGGER crm_request_responsible_cardinality AFTER INSERT OR UPDATE ON private.crm_requests DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.crm_responsible_cardinality_guard();
CREATE CONSTRAINT TRIGGER crm_responsible_cardinality AFTER INSERT OR DELETE ON private.crm_request_responsibles DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION private.crm_responsible_cardinality_guard();

CREATE FUNCTION private.crm_validate_responsibles(p_token text,p_request uuid,p_stage uuid,p_ids uuid[])
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE required boolean; terminal boolean; employee uuid;
BEGIN
 SELECT s.responsible_required,s.is_terminal INTO STRICT required,terminal FROM private.crm_requests q JOIN private.crm_process_stages s ON s.version_id=q.version_id AND s.id=p_stage WHERE q.id=p_request;
 IF (required AND cardinality(p_ids)=0) OR (terminal AND cardinality(p_ids)>0) THEN RAISE EXCEPTION 'Stage responsibility requirement not satisfied' USING errcode='22023'; END IF;
 FOREACH employee IN ARRAY p_ids LOOP
  PERFORM private.crm_validate_stage_responsible(p_token,p_request,p_stage,employee);
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_responsibles(text,uuid,uuid,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_replace_responsibles(p_request uuid,p_ids uuid[])
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 DELETE FROM private.crm_request_responsibles WHERE request_id=p_request AND NOT (user_id=ANY(p_ids));
 INSERT INTO private.crm_request_responsibles(request_id,user_id) SELECT p_request,x FROM unnest(p_ids) x ON CONFLICT DO NOTHING;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_replace_responsibles(uuid,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_wip_check_entry_many(p_token text,p_request uuid,p_previous_stage uuid,p_previous_responsibles uuid[],p_reason text)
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
 AND (w.scope='global' OR (w.scope='department' AND w.department_id=q.department_id) OR (w.scope='team' AND w.team_id=q.team_id) OR (w.scope='employee' AND EXISTS(SELECT 1 FROM private.crm_request_responsibles z WHERE z.request_id=q.id AND z.user_id=w.employee_id)))
 AND NOT EXISTS(SELECT 1 FROM private.crm_wip_rule_stages prev WHERE prev.rule_id=w.id AND prev.stage_id=p_previous_stage AND (w.scope<>'employee' OR w.employee_id=ANY(p_previous_responsibles)))
 ORDER BY w.id
 LOOP
  UPDATE private.crm_wip_rules SET lock_epoch=lock_epoch+1 WHERE id=v_rule RETURNING * INTO STRICT r;
  SELECT count(*) INTO v_count FROM private.crm_requests x
  JOIN private.crm_wip_rule_stages s ON s.stage_id=x.stage_id AND s.rule_id=r.id
  JOIN private.crm_process_stages st ON st.id=x.stage_id AND st.version_id=x.version_id AND NOT st.is_terminal
  WHERE x.process_id=r.process_id AND (r.scope='global' OR (r.scope='department' AND x.department_id=r.department_id) OR (r.scope='team' AND x.team_id=r.team_id) OR (r.scope='employee' AND EXISTS(SELECT 1 FROM private.crm_request_responsibles z WHERE z.request_id=x.id AND z.user_id=r.employee_id)));
  IF v_count>r.capacity THEN
   IF v_reason IS NULL THEN RAISE EXCEPTION 'Capacity limit reached' USING errcode='P0001',DETAIL='CRM_WIP_LIMIT'; END IF;
   INSERT INTO private.crm_wip_override_audit(request_id,request_revision,rule_id,actor_id,reason,capacity,occupancy_after)
   VALUES(q.id,q.revision,r.id,v_actor,v_reason,r.capacity,v_count);
  END IF;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_wip_check_entry_many(text,uuid,uuid,uuid[],text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_wip_check_entry(p_token text,p_request uuid,p_previous_stage uuid,p_reason text)
RETURNS void LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_wip_check_entry_many(p_token,p_request,p_previous_stage,ARRAY[]::uuid[],p_reason) $f$;
CREATE FUNCTION public.local_crm_request_responsibles_set(p_token text,p_request uuid,p_expected_revision bigint,p_employees uuid[],p_wip_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; v_actor uuid; v_revision bigint; v_old uuid[]; v_new uuid[];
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
 v_old:=private.crm_responsible_ids(p_request); v_new:=private.crm_normalize_responsibles(p_employees);
 PERFORM private.crm_validate_responsibles(p_token,p_request,q.stage_id,v_new);
 IF v_old=v_new THEN
  RETURN jsonb_build_object('id',p_request,'revision',q.revision::text,'stage_responsible_ids',v_new,'changed',false);
 END IF;
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,q.stage_id,v_old,p_wip_reason);
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.stage_responsible.changed',jsonb_build_object('stage_id',q.stage_id,'from_responsible_ids',v_old,'to_responsible_ids',v_new));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_responsible_ids',v_new,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_responsibles_set(text,uuid,bigint,uuid[],text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_responsibles_set(text,uuid,bigint,uuid[],text) TO service_role;
CREATE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[];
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
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_handoff_many(text,uuid,bigint,uuid,boolean,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_request_transition_wip(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_handoff_many(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,ARRAY[]::uuid[]) $f$;
CREATE FUNCTION public.local_crm_request_handoff_many(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_next_responsibles uuid[],p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_handoff_many(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsibles) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_handoff_many(text,uuid,bigint,uuid,boolean,uuid[],text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_handoff_many(text,uuid,bigint,uuid,boolean,uuid[],text) TO service_role;
CREATE FUNCTION private.crm_board_handoff_many(p_token text, p_board uuid, p_request uuid, p_source uuid, p_target uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text,p_next_responsibles uuid[])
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
 RETURN private.crm_request_handoff_many(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsibles);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_board_handoff_many(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_board_move_wip(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_board_handoff_many(p_token,p_board,p_request,p_source,p_target,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,ARRAY[]::uuid[]) $f$;
CREATE FUNCTION public.local_crm_board_handoff_many(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_next_responsibles uuid[],p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_board_handoff_many(p_token,p_board,p_request,p_source,p_target,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason,p_next_responsibles) $f$;
REVOKE ALL ON FUNCTION public.local_crm_board_handoff_many(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,uuid[],text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_handoff_many(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,uuid[],text) TO service_role;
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
 IF NOT p_active AND EXISTS(SELECT 1 FROM private.crm_request_responsibles WHERE request_id=p_request AND user_id=p_user) THEN RAISE EXCEPTION 'Clear current stage responsibility before removing participant' USING errcode='55000'; END IF;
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
CREATE FUNCTION private.crm_request_create_many(p_token text, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_version uuid; v_stage uuid; v_request private.crm_requests%ROWTYPE; v_employee uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid request fields' USING errcode='22023';
 END IF;
 SELECT id INTO v_version FROM private.crm_process_versions
 WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 SELECT id INTO v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 IF v_stage IS NULL OR NOT private.crm_validate_process_graph(v_version)
 THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 INSERT INTO private.crm_requests(title,description,created_by,process_id,version_id,stage_id,department_id,team_id)
 VALUES(btrim(p_title),p_description,v_actor,p_process,v_version,v_stage,p_department,p_team)
 RETURNING * INTO v_request;
 -- On creation there are no existing participants; this explicit command
 -- requires scoped view/assign before creating participant relationships.
 IF cardinality(p_employees)>0 AND (NOT private.crm_has_request_permission(p_token,'tasks.view_details',v_request.id)
 OR NOT private.crm_has_request_permission(p_token,'tasks.assign',v_request.id)) THEN RAISE EXCEPTION 'Initial assignment denied' USING errcode='42501'; END IF;
 FOREACH v_employee IN ARRAY p_employees LOOP
  IF v_employee=v_actor OR NOT private.crm_participant_eligible(v_request.id,v_employee) THEN RAISE EXCEPTION 'Initial participant not eligible' USING errcode='42501'; END IF;
  INSERT INTO private.crm_request_participants(request_id,user_id) VALUES(v_request.id,v_employee);
 END LOOP;
 PERFORM private.crm_validate_responsibles(p_token,v_request.id,v_stage,p_employees);
 PERFORM private.crm_replace_responsibles(v_request.id,p_employees);
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(v_request.id,v_actor,0,'request.created',CASE WHEN cardinality(p_employees)=0 THEN '["title","description","stage_id"]'::jsonb ELSE jsonb_build_object('fields',jsonb_build_array('title','description','stage_id'),'to_responsible_ids',p_employees) END);
 PERFORM private.crm_wip_check_entry(p_token,v_request.id,NULL,p_wip_reason);
 RETURN jsonb_build_object('id',v_request.id,'number',v_request.number::text,'revision','0','stage_id',v_stage,'stage_responsible_ids',p_employees);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_many(text,uuid,uuid,uuid,text,text,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_request_create_once_many(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_digest bytea; v_existing private.crm_request_creation_keys%ROWTYPE; v_result jsonb; v_ids uuid[]; v_payload jsonb;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_operation_id IS NULL OR p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid creation operation' USING errcode='22023';
 END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_wip_reason IS NOT NULL AND length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid capacity override reason' USING errcode='22023'; END IF;
 v_ids:=private.crm_normalize_responsibles(p_employees);
 v_payload:=(CASE WHEN p_wip_reason IS NULL THEN jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description)
 ELSE jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description,'wip_override',regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) END);
 IF cardinality(v_ids)>0 THEN v_payload:=v_payload||jsonb_build_array('responsibles',to_jsonb(v_ids)); END IF;
 v_digest:=extensions.digest(v_payload::text,'sha256');
 -- Unique constraint serializes identical actor/key submissions, including
 -- concurrent transactions. An exception rolls back both receipt and request.
 INSERT INTO private.crm_request_creation_keys(actor_id,operation_id,payload_digest)
 VALUES(v_actor,p_operation_id,v_digest) ON CONFLICT(actor_id,operation_id) DO NOTHING;
 SELECT * INTO STRICT v_existing FROM private.crm_request_creation_keys
 WHERE actor_id=v_actor AND operation_id=p_operation_id FOR UPDATE;
 IF v_existing.payload_digest IS DISTINCT FROM v_digest
 THEN RAISE EXCEPTION 'Creation operation payload mismatch' USING errcode='22023'; END IF;
 IF v_existing.receipt IS NOT NULL THEN
  IF cardinality(v_ids)>0 AND (NOT private.crm_has_request_permission(p_token,'tasks.view_details',v_existing.request_id) OR NOT private.crm_has_request_permission(p_token,'tasks.assign',v_existing.request_id)) THEN RAISE EXCEPTION 'Initial assignment replay denied' USING errcode='42501'; END IF;
  IF p_wip_reason IS NOT NULL AND NOT private.crm_has_request_permission(p_token,'requests.wip_override',v_existing.request_id) THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_many(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,v_ids);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_once_many(text,uuid,uuid,uuid,uuid,text,text,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_request_create_once_wip(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_create_once_many(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason,ARRAY[]::uuid[]) $f$;
CREATE OR REPLACE FUNCTION private.crm_request_create_wip(p_token text,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_create_many(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,ARRAY[]::uuid[]) $f$;
CREATE FUNCTION public.local_crm_request_create_with_responsibles(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_employees uuid[],p_wip_reason text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_create_once_many(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_with_responsibles(text,uuid,uuid,uuid,uuid,text,text,uuid[],text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_with_responsibles(text,uuid,uuid,uuid,uuid,text,text,uuid[],text) TO service_role;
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
 'responsible_required',s.responsible_required,
 'stage_responsible_ids',private.crm_responsible_ids(q.id),
 'stage_responsibles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',z.user_id,'name',rp.full_name,'needs_review',NOT private.crm_participant_eligible(q.id,z.user_id)) ORDER BY rp.full_name,z.user_id) FROM private.crm_request_responsibles z JOIN public.profiles rp ON rp.id=z.user_id WHERE z.request_id=q.id),'[]'::jsonb),
 'can_view_wip_audit',private.crm_has_request_permission(p_token,'requests.wip_audit_view',q.id),
 'can_override_wip',private.crm_has_request_permission(p_token,'requests.wip_override',q.id),
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,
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


CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;
REVOKE ALL ON FUNCTION private.crm_graph_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_process_draft_save(
 p_token text,p_expected_revision bigint,p_process uuid,p_version uuid,p_name text,p_graph jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE
 v_actor uuid; v_process uuid:=p_process; v_version uuid:=p_version;
 v_old jsonb:='null'::jsonb; v_new jsonb; v_revision bigint;
 v_no integer; v_published timestamptz;
 v_s jsonb; v_e jsonb; v_role jsonb; v_position integer:=0;
 v_uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF jsonb_typeof(p_graph) IS DISTINCT FROM 'object'
 OR pg_column_size(p_graph)>524288
 OR jsonb_typeof(p_graph->'stages') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_graph->'transitions') IS DISTINCT FROM 'array'
 OR (p_graph-ARRAY['stages','transitions'])<>'{}'::jsonb
 THEN RAISE EXCEPTION 'Invalid graph payload' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_graph->'stages')>32 OR jsonb_array_length(p_graph->'transitions')>992
 THEN RAISE EXCEPTION 'Graph size limit exceeded' USING errcode='22023'; END IF;
 -- Validate types before casts; reject unknown fields rather than silently
 -- dropping a condition or interpreting a client-supplied authorization.
 FOR v_s IN SELECT value FROM jsonb_array_elements(p_graph->'stages') LOOP
  IF jsonb_typeof(v_s) IS DISTINCT FROM 'object'
   OR (v_s-ARRAY['id','name','is_initial','is_terminal','responsible_required'])<>'{}'::jsonb
   OR jsonb_typeof(v_s->'id') IS DISTINCT FROM 'string'
   OR (v_s->>'id') !~* v_uuid_pattern
   OR jsonb_typeof(v_s->'name') IS DISTINCT FROM 'string'
   OR length(btrim(v_s->>'name')) NOT BETWEEN 1 AND 120
   OR jsonb_typeof(v_s->'is_initial') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_s->'is_terminal') IS DISTINCT FROM 'boolean'
   OR (v_s ? 'responsible_required' AND jsonb_typeof(v_s->'responsible_required') IS DISTINCT FROM 'boolean')
   OR ((v_s->>'is_terminal')::boolean AND coalesce((v_s->>'responsible_required')::boolean,false))
  THEN RAISE EXCEPTION 'Invalid stage' USING errcode='22023'; END IF;
 END LOOP;
 FOR v_e IN SELECT value FROM jsonb_array_elements(p_graph->'transitions') LOOP
  IF jsonb_typeof(v_e) IS DISTINCT FROM 'object'
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF jsonb_array_length(v_e->'allowed_roles')>256 THEN RAISE EXCEPTION 'Too many roles' USING errcode='22023'; END IF;
  FOR v_role IN SELECT value FROM jsonb_array_elements(v_e->'allowed_roles') LOOP
   IF jsonb_typeof(v_role) IS DISTINCT FROM 'string'
   OR NOT EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=v_role#>>'{}' AND r.active AND NOT r.is_system)
   THEN RAISE EXCEPTION 'Invalid transition role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;

 IF v_process IS NULL THEN
  IF v_version IS NOT NULL OR p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 1 AND 120
  THEN RAISE EXCEPTION 'Invalid new process' USING errcode='22023'; END IF;
  v_process:=gen_random_uuid();
  INSERT INTO private.e1_processes(id,name) VALUES(v_process,btrim(p_name));
 ELSE
  IF p_name IS NOT NULL THEN RAISE EXCEPTION 'Process rename is a separate operation' USING errcode='22023'; END IF;
  PERFORM 1 FROM private.e1_processes WHERE id=v_process AND active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Process unavailable' USING errcode='55000'; END IF;
 END IF;
 IF v_version IS NULL THEN
  SELECT coalesce(max(version_no),0)+1 INTO v_no FROM private.crm_process_versions WHERE process_id=v_process;
  INSERT INTO private.crm_process_versions(process_id,version_no) VALUES(v_process,v_no) RETURNING id INTO v_version;
 ELSE
  SELECT published_at INTO v_published FROM private.crm_process_versions
   WHERE id=v_version AND process_id=v_process FOR UPDATE;
  IF NOT FOUND OR v_published IS NOT NULL OR EXISTS(
   SELECT 1 FROM private.crm_requests WHERE version_id=v_version)
  THEN RAISE EXCEPTION 'Draft unavailable' USING errcode='55000'; END IF;
  v_old:=private.crm_graph_snapshot(v_version);
  -- Replace only this isolated draft. Any constraint failure rolls back the
  -- entire save, including deletions, grant changes and configuration audit.
  DELETE FROM private.crm_transition_role_grants WHERE version_id=v_version;
  DELETE FROM private.crm_process_transitions WHERE version_id=v_version;
  DELETE FROM private.crm_process_stages WHERE version_id=v_version;
 END IF;
 FOR v_s IN SELECT value FROM jsonb_array_elements(p_graph->'stages') LOOP
  INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal,responsible_required)
  VALUES((v_s->>'id')::uuid,v_version,btrim(v_s->>'name'),v_position,
   (v_s->>'is_initial')::boolean,(v_s->>'is_terminal')::boolean,coalesce((v_s->>'responsible_required')::boolean,false));
  v_position:=v_position+1;
 END LOOP;
 FOR v_e IN SELECT value FROM jsonb_array_elements(p_graph->'transitions') LOOP
  INSERT INTO private.crm_process_transitions(version_id,from_stage_id,to_stage_id,
   require_description,require_participant,require_confirmation)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean);
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) TO service_role;

-- Retire unshipped singular interfaces instead of maintaining two sources of truth.
DROP FUNCTION public.local_crm_request_responsible_set(text,uuid,bigint,uuid,text);
DROP FUNCTION public.local_crm_request_handoff(text,uuid,bigint,uuid,boolean,uuid,text);
DROP FUNCTION public.local_crm_board_handoff(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,uuid,text);
DROP FUNCTION private.crm_board_handoff_wip(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text,uuid);
DROP FUNCTION private.crm_request_handoff_wip(text,uuid,bigint,uuid,boolean,text,uuid);
DROP FUNCTION private.crm_wip_check_entry_scoped(text,uuid,uuid,uuid,text);
DROP TRIGGER crm_stage_responsible_nonterminal ON private.crm_requests;
DROP FUNCTION private.crm_stage_responsible_guard();
ALTER TABLE private.crm_requests DROP COLUMN stage_responsible_id;

-- Prospective access is evaluated without creating a temporary request or
-- assigning the actor. "created" is true for the prospective new author.
CREATE FUNCTION private.crm_has_prospective_request_permission(p_token text,p_key text,p_process uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug AND rp.permission_key=p_key
 JOIN private.e1_task_permission_scopes s ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
 WHERE p.id=private.local_actor(p_token) AND p.active AND (
 s.scope IN ('all','created')
 OR (s.scope='department' AND EXISTS(SELECT 1 FROM private.e1_department_members m WHERE m.department_id=p_department AND m.user_id=p.id AND m.active))
 OR (s.scope='team' AND EXISTS(SELECT 1 FROM private.e1_team_members m WHERE m.team_id=p_team AND m.user_id=p.id AND m.active))
 OR (s.scope='process' AND EXISTS(SELECT 1 FROM private.e1_task_permission_processes g WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key AND g.process_id=p_process))
 ));
$f$;
REVOKE ALL ON FUNCTION private.crm_has_prospective_request_permission(text,text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.local_crm_request_create_responsible_options(p_token text,p_process uuid,p_department uuid,p_team uuid,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; required boolean; v_version uuid; v_items jsonb:='[]'; v_next integer; v_can_assign boolean;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'Invalid options page' USING errcode='22023'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 SELECT responsible_required INTO required FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 IF NOT FOUND OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 v_can_assign:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'tasks.assign',p_process,p_department,p_team);
 IF v_can_assign THEN
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name) ORDER BY x.full_name,x.id),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id,p.full_name FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system
 JOIN public.app_users u ON u.id=p.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now())
 WHERE p.active AND p.id<>v_actor AND p.role NOT IN ('superuser','pending')
 AND (p_team IS NOT NULL AND EXISTS(SELECT 1 FROM private.e1_team_members m WHERE m.team_id=p_team AND m.user_id=p.id AND m.active)
 OR p_team IS NULL AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_department_members m WHERE m.department_id=p_department AND m.user_id=p.id AND m.active)))
 ORDER BY p.full_name,p.id LIMIT p_limit+1 OFFSET p_offset) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 END IF;
 RETURN jsonb_build_object('responsible_required',required,'can_assign',v_can_assign,'can_override_wip',private.crm_has_prospective_request_permission(p_token,'requests.wip_override',p_process,p_department,p_team),'items',v_items,'next_offset',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_responsible_options(text,uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_responsible_options(text,uuid,uuid,uuid,integer,integer) TO service_role;
