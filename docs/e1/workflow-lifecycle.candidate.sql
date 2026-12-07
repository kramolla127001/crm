-- E2 workflow graph and lifecycle candidate. Disposable replay only.
BEGIN;
INSERT INTO public.app_permissions(key,label,group_name) VALUES
 ('requests.transition','Выполнять переходы заявок','Заявки')
ON CONFLICT(key) DO NOTHING;
-- Additive candidate permission. Catalog parity must be updated before release.
CREATE TABLE private.crm_process_transitions (
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id),
 from_stage_id uuid NOT NULL,
 to_stage_id uuid NOT NULL,
 PRIMARY KEY(version_id,from_stage_id,to_stage_id),
 CHECK(from_stage_id<>to_stage_id),
 FOREIGN KEY(from_stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id),
 FOREIGN KEY(to_stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id)
);
ALTER TABLE private.crm_process_transitions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_process_transitions FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_transition_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_process_transitions
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

CREATE FUNCTION private.crm_validate_process_graph(p_version uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 WITH RECURSIVE
 stages AS (SELECT id,is_initial,is_terminal FROM private.crm_process_stages WHERE version_id=p_version),
 edges AS (SELECT from_stage_id, to_stage_id FROM private.crm_process_transitions WHERE version_id=p_version),
 reachable(id) AS (
   SELECT id FROM stages WHERE is_initial
   UNION
   SELECT e.to_stage_id FROM edges e JOIN reachable r ON r.id=e.from_stage_id
 ),
 finishable(id) AS (
   SELECT id FROM stages WHERE is_terminal
   UNION
   SELECT e.from_stage_id FROM edges e JOIN finishable f ON f.id=e.to_stage_id
 )
 SELECT (SELECT count(*) FROM stages) BETWEEN 2 AND 32
 AND (SELECT count(*) FROM stages WHERE is_initial)=1
 AND EXISTS(SELECT 1 FROM stages WHERE is_terminal)
 AND NOT EXISTS(SELECT 1 FROM edges e JOIN stages s ON s.id=e.from_stage_id WHERE s.is_terminal)
 AND NOT EXISTS(SELECT id FROM stages EXCEPT SELECT id FROM reachable)
 AND NOT EXISTS(SELECT id FROM stages EXCEPT SELECT id FROM finishable);
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_process_graph(uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Owner publication path: lock the common admin row before process/version.
-- This guard also applies to direct database publication, including fixtures.
CREATE FUNCTION private.crm_guard_graph_publication()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.published_at IS NOT NULL THEN
   RAISE EXCEPTION 'Create draft before publication' USING errcode='55000';
  END IF;
 ELSIF OLD.published_at IS NULL AND NEW.published_at IS NOT NULL THEN
  IF NOT private.crm_validate_process_graph(NEW.id) THEN
   RAISE EXCEPTION 'Invalid process graph' USING errcode='22023';
  END IF;
 END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_guard_graph_publication() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_graph_publish BEFORE INSERT OR UPDATE ON private.crm_process_versions
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_graph_publication();

-- New requests use only the highest published version. Older requests stay
-- pinned; no cross-version move or implicit upgrade. No automatic seeding.
CREATE FUNCTION public.local_crm_publish_process(p_token text,p_expected_revision bigint,p_version uuid)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_version private.crm_process_versions%ROWTYPE;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 SELECT * INTO v_version FROM private.crm_process_versions WHERE id=p_version FOR UPDATE;
 IF NOT FOUND OR v_version.published_at IS NOT NULL THEN
  RAISE EXCEPTION 'Draft unavailable' USING errcode='55000';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM private.e1_processes WHERE id=v_version.process_id AND active)
 THEN RAISE EXCEPTION 'Inactive process' USING errcode='55000'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_process_versions WHERE process_id=v_version.process_id
    AND published_at IS NOT NULL AND version_no>=v_version.version_no)
 THEN RAISE EXCEPTION 'Version must increase' USING errcode='55000'; END IF;
 UPDATE private.crm_process_versions SET published_at=clock_timestamp() WHERE id=p_version;
 RETURN private.e1_admin_record(v_actor,'process.publish',p_version::text,
 jsonb_build_object('published',false),jsonb_build_object('published',true,'version_no',v_version.version_no));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_publish_process(text,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_publish_process(text,bigint,uuid) TO service_role;

-- Explicit creation scope checked against prospective persisted context.
-- assigned is inapplicable before a request exists; created author is actor.
CREATE FUNCTION private.crm_may_create_request(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM public.profiles p
  JOIN public.app_roles r ON r.slug=p.role AND r.active
  JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug AND rp.permission_key='tasks.create'
  JOIN private.e1_task_permission_scopes s ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
  JOIN private.e1_processes pr ON pr.id=p_process AND pr.active
  WHERE p.id=private.local_actor(p_token) AND p.active
   AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_departments d WHERE d.id=p_department AND d.active))
   AND (p_team IS NULL OR EXISTS(SELECT 1 FROM private.e1_teams t WHERE t.id=p_team AND t.department_id=p_department AND t.active))
   AND (
    s.scope='all'
    OR (s.scope='created' AND p_department IS NULL AND p_team IS NULL)
    OR (s.scope='department' AND EXISTS(SELECT 1 FROM private.e1_department_members m WHERE m.department_id=p_department AND m.user_id=p.id AND m.active))
    OR (s.scope='team' AND EXISTS(SELECT 1 FROM private.e1_team_members m WHERE m.team_id=p_team AND m.user_id=p.id AND m.active))
    OR (s.scope='process' AND EXISTS(SELECT 1 FROM private.e1_task_permission_processes g WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key AND g.process_id=p_process))
   )
 );
$f$;
REVOKE ALL ON FUNCTION private.crm_may_create_request(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_request_create(p_token text,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_version uuid; v_stage uuid; v_request private.crm_requests%ROWTYPE;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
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
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(v_request.id,v_actor,0,'request.created','["title","description","stage_id"]'::jsonb);
 RETURN jsonb_build_object('id',v_request.id,'number',v_request.number::text,'revision','0','stage_id',v_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create(text,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create(text,uuid,uuid,uuid,text,text) TO service_role;

CREATE FUNCTION public.local_crm_request_transition(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_versions v JOIN private.crm_process_transitions e ON e.version_id=v.id
 JOIN private.crm_process_stages s ON s.id=e.from_stage_id AND s.version_id=e.version_id
 WHERE v.id=v_request.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal
 AND e.from_stage_id=v_request.stage_id AND e.to_stage_id=p_to_stage)
 THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object('from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition(text,uuid,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition(text,uuid,bigint,uuid) TO service_role;
COMMIT;
