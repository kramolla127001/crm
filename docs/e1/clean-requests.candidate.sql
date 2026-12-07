-- E1.2 clean data model candidate; only for isolated replay, not cloud.
-- No migration of old task IDs, status values, board requests or grants.
-- Reuse E1 identity, organization, permission and stable process registries.
BEGIN;
CREATE TABLE private.crm_process_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 version_no integer NOT NULL CHECK(version_no>0),
 published_at timestamptz,
 UNIQUE(process_id,version_no),
 UNIQUE(id,process_id)
);
CREATE TABLE private.crm_process_stages (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id),
 name text NOT NULL CHECK(length(btrim(name)) BETWEEN 1 AND 120),
 position integer NOT NULL CHECK(position>=0),
 is_initial boolean NOT NULL DEFAULT false,
 is_terminal boolean NOT NULL DEFAULT false,
 CHECK(NOT (is_initial AND is_terminal)),
 UNIQUE(id,version_id), UNIQUE(version_id,position)
);
CREATE UNIQUE INDEX crm_process_one_initial ON private.crm_process_stages(version_id) WHERE is_initial;
CREATE TABLE private.crm_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 number bigint GENERATED ALWAYS AS IDENTITY UNIQUE,
 title text NOT NULL CHECK(length(btrim(title)) BETWEEN 1 AND 200),
 description text NOT NULL DEFAULT '' CHECK(length(description)<=20000),
 priority text NOT NULL DEFAULT 'normal' CHECK(priority IN ('low','normal','high','urgent')),
 created_by uuid NOT NULL REFERENCES public.profiles(id),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 version_id uuid NOT NULL,
 stage_id uuid NOT NULL,
 department_id uuid REFERENCES private.e1_departments(id),
 team_id uuid,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(team_id IS NULL OR department_id IS NOT NULL),
 FOREIGN KEY(team_id,department_id) REFERENCES private.e1_teams(id,department_id),
 FOREIGN KEY(version_id,process_id) REFERENCES private.crm_process_versions(id,process_id),
 FOREIGN KEY(stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id)
);
-- Participant is a resource relationship, not a security role.
CREATE TABLE private.crm_request_participants (
 request_id uuid NOT NULL REFERENCES private.crm_requests(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 PRIMARY KEY(request_id,user_id)
);
CREATE INDEX crm_request_participants_user ON private.crm_request_participants(user_id,request_id);
CREATE INDEX crm_requests_process_stage ON private.crm_requests(process_id,stage_id);
CREATE INDEX crm_requests_department ON private.crm_requests(department_id);
CREATE INDEX crm_requests_team ON private.crm_requests(team_id);
CREATE TABLE private.crm_request_events (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 request_id uuid NOT NULL REFERENCES private.crm_requests(id),
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 revision bigint NOT NULL CHECK(revision>=0),
 action text NOT NULL,
 changed_fields jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(request_id,revision)
);
ALTER TABLE private.crm_process_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_process_stages ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_request_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_request_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_process_versions,private.crm_process_stages,private.crm_requests,
 private.crm_request_participants,private.crm_request_events FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SEQUENCE private.crm_requests_number_seq,private.crm_request_events_id_seq
 FROM PUBLIC,anon,authenticated,service_role;

-- Published definitions cannot be altered through this candidate.
-- E2 will add protected publication and transition graph validation.
CREATE FUNCTION private.crm_guard_published_definition()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF TG_TABLE_NAME='crm_process_versions' THEN
  IF OLD.published_at IS NOT NULL THEN
   RAISE EXCEPTION 'Published version immutable' USING errcode='55000';
  END IF;
 ELSE
  -- Lock version rows to serialize stage changes with future publication.
  IF TG_OP<>'INSERT' THEN
   PERFORM 1 FROM private.crm_process_versions WHERE id=OLD.version_id FOR UPDATE;
   IF EXISTS(SELECT 1 FROM private.crm_process_versions WHERE id=OLD.version_id AND published_at IS NOT NULL)
   THEN RAISE EXCEPTION 'Published stage immutable' USING errcode='55000'; END IF;
  END IF;
  IF TG_OP<>'DELETE' THEN
   PERFORM 1 FROM private.crm_process_versions WHERE id=NEW.version_id FOR UPDATE;
   IF EXISTS(SELECT 1 FROM private.crm_process_versions WHERE id=NEW.version_id AND published_at IS NOT NULL)
   THEN RAISE EXCEPTION 'Published stage immutable' USING errcode='55000'; END IF;
  END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_guard_published_definition() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_version_immutable BEFORE UPDATE OR DELETE ON private.crm_process_versions
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();
CREATE TRIGGER crm_stage_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_process_stages
 FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

-- Same six explicit scopes, now bound to the single target request model.
CREATE FUNCTION private.crm_has_request_permission(p_token text,p_key text,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM public.profiles p
  JOIN public.app_roles r ON r.slug=p.role AND r.active
  JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug
  JOIN public.app_permissions perm ON perm.key=rp.permission_key
  JOIN private.e1_task_permission_scopes s ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
  JOIN private.crm_requests q ON q.id=p_request
  WHERE p.id=private.local_actor(p_token) AND p.active AND perm.key=p_key
   AND (s.scope='all'
    OR (s.scope='created' AND q.created_by=p.id)
    OR (s.scope='assigned' AND EXISTS(SELECT 1 FROM private.crm_request_participants x WHERE x.request_id=q.id AND x.user_id=p.id))
    OR (s.scope='team' AND EXISTS(
     SELECT 1 FROM private.e1_team_members m
     JOIN private.e1_teams tm ON tm.id=m.team_id AND tm.active
     JOIN private.e1_departments d ON d.id=tm.department_id AND d.active
     WHERE m.team_id=q.team_id AND m.user_id=p.id AND m.active))
    OR (s.scope='department' AND EXISTS(
     SELECT 1 FROM private.e1_department_members m
     JOIN private.e1_departments d ON d.id=m.department_id AND d.active
     WHERE m.department_id=q.department_id AND m.user_id=p.id AND m.active))
    OR (s.scope='process' AND EXISTS(
     SELECT 1 FROM private.e1_task_permission_processes g
     JOIN private.e1_processes pr ON pr.id=g.process_id AND pr.active
     WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key AND g.process_id=q.process_id))
   )
 );
$f$;
REVOKE ALL ON FUNCTION private.crm_has_request_permission(text,text,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- First two operations on the target model; no legacy endpoint fallback.
CREATE FUNCTION public.local_crm_request_summary(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v jsonb;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,
  'process_id',q.process_id,'version_id',q.version_id,'stage_id',q.stage_id,'revision',q.revision::text)
 INTO v FROM private.crm_requests q
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_summary(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_summary(text,uuid) TO service_role;

-- Typed, fixed field mutation. No dynamic SQL or client-supplied permission.
-- Serialize with E1 administration via singleton lock; other future security
-- mutations must adopt the same locking protocol before rollout.
CREATE FUNCTION public.local_crm_request_edit_description(
 p_token text,p_request uuid,p_expected_revision bigint,p_description text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.edit_description',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id
  WHERE s.id=v_request.stage_id AND v.id=v_request.version_id AND NOT s.is_terminal AND v.published_at IS NOT NULL)
 THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF p_description IS NULL OR length(p_description)>20000 THEN RAISE EXCEPTION 'Invalid description' USING errcode='22023'; END IF;
 IF p_description IS NOT DISTINCT FROM v_request.description THEN
  RETURN jsonb_build_object('id',p_request,'revision',v_request.revision::text,'changed',false);
 END IF;
 UPDATE private.crm_requests SET description=p_description,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 -- Audit which field changed, without duplicating possibly sensitive content.
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.description.updated',jsonb_build_array('description'));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_edit_description(text,uuid,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_edit_description(text,uuid,bigint,text) TO service_role;
COMMIT;
