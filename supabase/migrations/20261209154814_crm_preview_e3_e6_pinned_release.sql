-- Approved Preview E3-E6 release; 24 pinned candidates in tested order.
DO $preflight$ BEGIN
 IF (SELECT count(*) FROM supabase_migrations.schema_migrations)<>28 OR (SELECT max(version) FROM supabase_migrations.schema_migrations)<>'20261207111909'
 OR EXISTS(SELECT 1 FROM private.crm_requests) OR EXISTS(SELECT 1 FROM private.crm_request_events)
 OR (SELECT count(*) FROM public.app_users)<>1
 OR to_regclass('private.crm_system_settings') IS NOT NULL OR to_regclass('private.crm_analytics_reports') IS NOT NULL OR to_regclass('private.crm_analytics_library') IS NOT NULL
 THEN RAISE EXCEPTION 'Preview baseline changed; stop deployment'; END IF;
END $preflight$;
-- docs/e3/workflow-wip.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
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

-- docs/e3/workflow-wip-integration.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
-- Canonical mutation authorization. The caller must first acquire the
-- E1 configuration lock (shared for requests, exclusive for configuration).
-- Existing read-only projections intentionally retain snapshot authorization.
CREATE FUNCTION private.crm_lock_mutation_actor(p_token text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_role text; v_session_actor uuid;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RETURN NULL; END IF;
 BEGIN
  SELECT user_id INTO v_session_actor FROM private.app_sessions
   WHERE token_digest=encode(extensions.digest(p_token,'sha256'),'hex') AND user_id=v_actor FOR SHARE NOWAIT;
  IF NOT FOUND THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.app_users WHERE id=v_actor FOR SHARE NOWAIT;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT role INTO v_role FROM public.profiles WHERE id=v_actor FOR SHARE NOWAIT;
  IF NOT FOUND THEN RETURN NULL; END IF;
  PERFORM 1 FROM public.app_roles WHERE slug=v_role FOR SHARE NOWAIT;
  IF NOT FOUND THEN RETURN NULL; END IF;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'Authorization changed; refresh and retry' USING errcode='40001';
 END;
 -- Resolve session, account and role again after the locks; E1 grants and
 -- membership changes are serialized by the caller's configuration lock.
 IF private.local_actor(p_token) IS DISTINCT FROM v_session_actor THEN RETURN NULL; END IF;
 RETURN v_actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_lock_mutation_actor(text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.e1_admin_guard(p_token text,p_expected_revision bigint)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE
 v_state private.e1_admin_state%ROWTYPE;
 v_actor uuid;
BEGIN
 SELECT * INTO v_state FROM private.e1_admin_state WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'E1 owner not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL OR v_actor<>v_state.owner_id OR NOT EXISTS (
   SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role
   WHERE p.id=v_actor AND p.active AND r.active AND r.slug='superuser'
 ) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_state.revision THEN
   RAISE EXCEPTION 'Configuration revision conflict' USING errcode='40001';
 END IF;
 RETURN v_actor;
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_guard(text,bigint) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_request_edit_description(
 p_token text,p_request uuid,p_expected_revision bigint,p_description text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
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

-- E3.6 integration candidate: preserve existing RPCs, add explicit override RPCs.
-- Definitions derived from the verified Preview functions; no cloud writes.
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override']::text[]; $function$;

CREATE FUNCTION private.crm_request_create_wip(p_token text, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_version uuid; v_stage uuid; v_request private.crm_requests%ROWTYPE;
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
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(v_request.id,v_actor,0,'request.created','["title","description","stage_id"]'::jsonb);
 PERFORM private.crm_wip_check_entry(p_token,v_request.id,NULL,p_wip_reason);
 RETURN jsonb_build_object('id',v_request.id,'number',v_request.number::text,'revision','0','stage_id',v_stage);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_wip(text,uuid,uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_request_create_once_wip(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_digest bytea; v_existing private.crm_request_creation_keys%ROWTYPE; v_result jsonb;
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
 v_digest:=extensions.digest((CASE WHEN p_wip_reason IS NULL THEN jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description)
 ELSE jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description,'wip_override',regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) END)::text,'sha256');
 -- Unique constraint serializes identical actor/key submissions, including
 -- concurrent transactions. An exception rolls back both receipt and request.
 INSERT INTO private.crm_request_creation_keys(actor_id,operation_id,payload_digest)
 VALUES(v_actor,p_operation_id,v_digest) ON CONFLICT(actor_id,operation_id) DO NOTHING;
 SELECT * INTO STRICT v_existing FROM private.crm_request_creation_keys
 WHERE actor_id=v_actor AND operation_id=p_operation_id FOR UPDATE;
 IF v_existing.payload_digest IS DISTINCT FROM v_digest
 THEN RAISE EXCEPTION 'Creation operation payload mismatch' USING errcode='22023'; END IF;
 IF v_existing.receipt IS NOT NULL THEN
  IF p_wip_reason IS NOT NULL AND NOT private.crm_has_request_permission(p_token,'requests.wip_override',v_existing.request_id) THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_wip(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_once_wip(text,uuid,uuid,uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_request_transition_wip(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text)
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
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation));
 PERFORM private.crm_wip_check_entry(p_token,p_request,v_request.stage_id,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_transition_wip(text,uuid,bigint,uuid,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_board_move_wip(p_token text, p_board uuid, p_request uuid, p_source uuid, p_target uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text)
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
 RETURN private.crm_request_transition_wip(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_board_move_wip(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_once(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_create_once_wip(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,NULL::text) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text) TO service_role;
CREATE FUNCTION public.local_crm_request_create_once_override(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF p_wip_reason IS NULL OR length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid capacity override reason' USING errcode='22023'; END IF;
 RETURN private.crm_request_create_once_wip(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_once_override(text,uuid,uuid,uuid,uuid,text,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_once_override(text,uuid,uuid,uuid,uuid,text,text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.local_crm_request_transition_checked(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_transition_wip(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,NULL::text) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean) TO service_role;
CREATE FUNCTION public.local_crm_request_transition_checked_override(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_wip_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF p_wip_reason IS NULL OR length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid capacity override reason' USING errcode='22023'; END IF;
 RETURN private.crm_request_transition_wip(p_token,p_request,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition_checked_override(text,uuid,bigint,uuid,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition_checked_override(text,uuid,bigint,uuid,boolean,text) TO service_role;

CREATE OR REPLACE FUNCTION public.local_crm_board_move(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_board_move_wip(p_token,p_board,p_request,p_source,p_target,p_expected_revision,p_to_stage,p_confirmed,NULL::text) $f$;
REVOKE ALL ON FUNCTION public.local_crm_board_move(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_move(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean) TO service_role;
CREATE FUNCTION public.local_crm_board_move_override(p_token text,p_board uuid,p_request uuid,p_source uuid,p_target uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean,p_wip_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF p_wip_reason IS NULL OR length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid capacity override reason' USING errcode='22023'; END IF;
 RETURN private.crm_board_move_wip(p_token,p_board,p_request,p_source,p_target,p_expected_revision,p_to_stage,p_confirmed,p_wip_reason);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_board_move_override(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_board_move_override(text,uuid,uuid,uuid,uuid,bigint,uuid,boolean,text) TO service_role;

-- Retain the former internal creation signature as a guarded adapter, never a service endpoint.
CREATE OR REPLACE FUNCTION public.local_crm_request_create(p_token text,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_create_wip(p_token,p_process,p_department,p_team,p_title,p_description,NULL::text) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create(text,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

-- docs/e3/board-wip-warning.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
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

-- docs/e3/stage-responsibility.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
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

-- docs/e3/wip-audit.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
-- E3.6 audit projection candidate, isolated only. No default grants.
INSERT INTO public.app_permissions(key,label,group_name)
VALUES('requests.wip_audit_view','Просматривать журнал превышений WIP','Заявки')
ON CONFLICT(key) DO NOTHING;
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view']::text[]; $function$;


-- Each successful override is a single request revision, even if it exceeds
-- several rules. Paginate events by revision (including revision zero).
-- Do not disclose rule IDs, capacity, hidden occupancy or employee bucket IDs.
-- Scope is evaluated at read time, not inferred from previous override rights.
CREATE FUNCTION public.local_crm_request_wip_audit(p_token text,p_request uuid,p_limit integer,p_before bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_has_request_permission(p_token,'requests.wip_audit_view',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid audit page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('revision',x.request_revision::text,'actor_name',p.full_name,
 'reason',x.reason,'created_at',x.created_at,'action',e.action) ORDER BY x.request_revision DESC),'[]'::jsonb)
 INTO v_items
 FROM (SELECT DISTINCT ON (a.request_revision) a.request_revision,a.actor_id,a.reason,a.created_at
 FROM private.crm_wip_override_audit a WHERE a.request_id=p_request AND (p_before IS NULL OR a.request_revision<p_before)
 ORDER BY a.request_revision DESC,a.rule_id LIMIT p_limit+1) x
 JOIN public.profiles p ON p.id=x.actor_id
 JOIN private.crm_request_events e ON e.request_id=p_request AND e.revision=x.request_revision;
 IF jsonb_array_length(v_items)>p_limit THEN
  v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'revision';
 END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_wip_audit(text,uuid,integer,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_wip_audit(text,uuid,integer,bigint) TO service_role;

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
 'stage_responsible_name',(SELECT rp.full_name FROM public.profiles rp WHERE rp.id=q.stage_responsible_id),
 'stage_responsible_needs_review',q.stage_responsible_id IS NOT NULL AND NOT private.crm_participant_eligible(q.id,q.stage_responsible_id),
 'can_view_wip_audit',private.crm_has_request_permission(p_token,'requests.wip_audit_view',q.id),
 'can_override_wip',private.crm_has_request_permission(p_token,'requests.wip_override',q.id),
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'require_confirmation',e.require_confirmation,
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


-- Existing assignment permissions and pagination stay unchanged. Expose a
-- generic eligibility hint only, without disclosing why an employee is unavailable.
CREATE OR REPLACE FUNCTION public.local_crm_request_participants(p_token text,p_request uuid,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_items jsonb; v_next integer; v_edit boolean; v_revision bigint;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_has_request_permission(p_token,'tasks.assign',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid participant page' USING errcode='22023'; END IF;
 SELECT q.revision,v.published_at IS NOT NULL AND NOT s.is_terminal INTO v_revision,v_edit
 FROM private.crm_requests q JOIN private.crm_process_versions v ON v.id=q.version_id
 JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id WHERE q.id=p_request;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name,'assigned',x.assigned,'can_add',x.can_add,'can_be_responsible',x.assigned AND x.eligible)
 ORDER BY x.assigned DESC,x.full_name,x.id),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id,p.full_name, EXISTS(SELECT 1 FROM private.crm_request_participants m WHERE m.request_id=p_request AND m.user_id=p.id) assigned,
 v_edit AND p.id<>v_actor AND private.crm_participant_eligible(p_request,p.id) can_add,
 v_edit AND private.crm_participant_eligible(p_request,p.id) eligible
 FROM public.profiles p WHERE EXISTS(SELECT 1 FROM private.crm_request_participants m WHERE m.request_id=p_request AND m.user_id=p.id)
 OR (v_edit AND p.id<>v_actor AND private.crm_participant_eligible(p_request,p.id))
 ORDER BY assigned DESC,p.full_name,p.id LIMIT p_limit+1 OFFSET p_offset) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'revision',v_revision::text,'editable',v_edit);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_participants(text,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_participants(text,uuid,integer,integer) TO service_role;

-- docs/e3/multi-responsibility.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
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

-- docs/e3/transition-completion.candidate.sql @ 80ecd4f45e520e77e4893e6e1cf39ebaccf17129
-- E3.7 configurable per-transition completion quorum; no automatic grants.
ALTER TABLE private.crm_process_transitions ADD COLUMN completion_mode text NOT NULL DEFAULT 'none', ADD COLUMN completion_count integer;
ALTER TABLE private.crm_process_transitions ADD CONSTRAINT crm_transition_completion_config CHECK(
 (completion_mode IN ('none','one','all') AND completion_count IS NULL)
 OR (completion_mode='count' AND completion_count IS NOT NULL AND completion_count BETWEEN 1 AND 100));
INSERT INTO public.app_permissions(key,label,group_name) VALUES('requests.approve_transition','Подтверждать выполнение перехода как ответственный','Заявки') ON CONFLICT(key) DO NOTHING;
CREATE TABLE private.crm_request_transition_approvals (
 request_id uuid NOT NULL REFERENCES private.crm_requests(id),
 version_id uuid NOT NULL,from_stage_id uuid NOT NULL,to_stage_id uuid NOT NULL,
 user_id uuid NOT NULL REFERENCES public.profiles(id),approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(request_id,to_stage_id,user_id),
 FOREIGN KEY(version_id,from_stage_id,to_stage_id) REFERENCES private.crm_process_transitions(version_id,from_stage_id,to_stage_id)
);
ALTER TABLE private.crm_request_transition_approvals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_request_transition_approvals FROM PUBLIC,anon,authenticated,service_role;

-- Active votes are projections; historical votes remain in request events.
CREATE FUNCTION private.crm_invalidate_transition_approvals()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF TG_TABLE_NAME='crm_requests' THEN
  IF (OLD.stage_id,OLD.version_id,OLD.process_id,OLD.title,OLD.description,OLD.priority,OLD.department_id,OLD.team_id,OLD.created_by)
   IS DISTINCT FROM (NEW.stage_id,NEW.version_id,NEW.process_id,NEW.title,NEW.description,NEW.priority,NEW.department_id,NEW.team_id,NEW.created_by)
  THEN DELETE FROM private.crm_request_transition_approvals WHERE request_id=NEW.id; END IF;
 ELSE
  IF TG_OP IN ('DELETE','UPDATE') THEN DELETE FROM private.crm_request_transition_approvals WHERE request_id=OLD.request_id; END IF;
  IF TG_OP IN ('INSERT','UPDATE') THEN DELETE FROM private.crm_request_transition_approvals WHERE request_id=NEW.request_id; END IF;
 END IF;
 RETURN NULL;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_invalidate_transition_approvals() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_request_invalidate_approvals AFTER UPDATE ON private.crm_requests FOR EACH ROW EXECUTE FUNCTION private.crm_invalidate_transition_approvals();
CREATE TRIGGER crm_responsibles_invalidate_approvals AFTER INSERT OR UPDATE OR DELETE ON private.crm_request_responsibles FOR EACH ROW EXECUTE FUNCTION private.crm_invalidate_transition_approvals();
CREATE TRIGGER crm_participants_invalidate_approvals AFTER INSERT OR UPDATE OR DELETE ON private.crm_request_participants FOR EACH ROW EXECUTE FUNCTION private.crm_invalidate_transition_approvals();
CREATE FUNCTION private.crm_has_request_permission_for_user(p_user uuid,p_key text,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(
  SELECT 1 FROM public.profiles p
  JOIN public.app_roles r ON r.slug=p.role AND r.active
  JOIN private.e1_role_permissions rp ON rp.role_slug=r.slug
  JOIN public.app_permissions perm ON perm.key=rp.permission_key
  JOIN private.e1_task_permission_scopes s ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
  JOIN private.crm_requests q ON q.id=p_request
  WHERE p.id=p_user AND p.active AND perm.key=p_key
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
REVOKE ALL ON FUNCTION private.crm_has_request_permission_for_user(uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION private.crm_has_request_permission(p_token text,p_key text,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_has_request_permission_for_user(private.local_actor(p_token),p_key,p_request) $f$;
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition']::text[]; $function$;



CREATE FUNCTION private.crm_completion_eligible(p_request uuid,p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT EXISTS(SELECT 1 FROM private.crm_request_responsibles WHERE request_id=p_request AND user_id=p_user)
 AND private.crm_participant_eligible(p_request,p_user)
 AND private.crm_has_request_permission_for_user(p_user,'tasks.view_details',p_request)
 AND private.crm_has_request_permission_for_user(p_user,'requests.approve_transition',p_request) $f$;
REVOKE ALL ON FUNCTION private.crm_completion_eligible(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_completion_status(p_request uuid,p_to_stage uuid,p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE e private.crm_process_transitions%ROWTYPE; total integer; valid_count integer; needed integer;
BEGIN
 SELECT t.* INTO e FROM private.crm_requests q JOIN private.crm_process_transitions t ON t.version_id=q.version_id AND t.from_stage_id=q.stage_id AND t.to_stage_id=p_to_stage WHERE q.id=p_request;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT count(*) INTO total FROM private.crm_request_responsibles WHERE request_id=p_request;
 SELECT count(*) INTO valid_count FROM private.crm_request_transition_approvals a WHERE a.request_id=p_request AND a.version_id=e.version_id AND a.from_stage_id=e.from_stage_id AND a.to_stage_id=e.to_stage_id AND private.crm_completion_eligible(p_request,a.user_id);
 needed:=CASE e.completion_mode WHEN 'none' THEN 0 WHEN 'one' THEN 1 WHEN 'all' THEN greatest(total,1) ELSE e.completion_count END;
 RETURN jsonb_build_object('mode',e.completion_mode,'required',needed,'confirmed',valid_count,'responsible_count',total,'ready',valid_count>=needed,
 'my_approved',EXISTS(SELECT 1 FROM private.crm_request_transition_approvals a WHERE a.request_id=p_request AND a.version_id=e.version_id AND a.from_stage_id=e.from_stage_id AND a.to_stage_id=e.to_stage_id AND a.user_id=p_actor),
 'can_approve',e.completion_mode<>'none' AND private.crm_completion_eligible(p_request,p_actor));
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_completion_status(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- E1 config and canonical request locks precede voter eligibility locks.
CREATE FUNCTION private.crm_completion_guard(p_request uuid,p_to_stage uuid,p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE st jsonb; employee uuid; v_role text; voters uuid[];
BEGIN
 st:=private.crm_completion_status(p_request,p_to_stage,p_actor);
 IF st IS NULL THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 IF st->>'mode'='none' THEN RETURN st; END IF;
 SELECT coalesce(array_agg(a.user_id ORDER BY a.user_id),ARRAY[]::uuid[]) INTO voters
 FROM private.crm_request_transition_approvals a JOIN private.crm_requests q ON q.id=a.request_id AND q.version_id=a.version_id AND q.stage_id=a.from_stage_id WHERE a.request_id=p_request AND a.to_stage_id=p_to_stage;
 FOREACH employee IN ARRAY voters LOOP
  BEGIN
   PERFORM 1 FROM public.app_users WHERE id=employee FOR SHARE NOWAIT;
   SELECT role INTO v_role FROM public.profiles WHERE id=employee FOR SHARE NOWAIT;
   PERFORM 1 FROM public.app_roles WHERE slug=v_role FOR SHARE NOWAIT;
  EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'Approver eligibility changed; refresh and retry' USING errcode='40001'; END;
 END LOOP;
 st:=private.crm_completion_status(p_request,p_to_stage,p_actor);
 IF st->>'ready' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Transition approval quorum not reached' USING errcode='P0001',DETAIL='CRM_COMPLETION_REQUIRED'; END IF;
 RETURN st;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_completion_guard(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.local_crm_request_transition_approval_set(p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_approved boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; actor uuid; v_revision bigint; st jsonb; present boolean;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_completion_eligible(p_request,actor) THEN RAISE EXCEPTION 'Approval access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF p_approved IS NULL OR NOT EXISTS(SELECT 1 FROM private.crm_process_versions v JOIN private.crm_process_stages s ON s.version_id=v.id WHERE v.id=q.version_id AND v.published_at IS NOT NULL AND s.id=q.stage_id AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Invalid approval' USING errcode='22023'; END IF;
 st:=private.crm_completion_status(p_request,p_to_stage,actor);
 IF st IS NULL OR st->>'mode'='none' THEN RAISE EXCEPTION 'Approval unavailable' USING errcode='55000'; END IF;
 present:=(st->>'my_approved')::boolean;
 IF present=p_approved THEN RETURN jsonb_build_object('id',p_request,'revision',q.revision::text,'changed',false,'completion',st); END IF;
 IF p_approved THEN INSERT INTO private.crm_request_transition_approvals(request_id,version_id,from_stage_id,to_stage_id,user_id) VALUES(q.id,q.version_id,q.stage_id,p_to_stage,actor);
 ELSE DELETE FROM private.crm_request_transition_approvals WHERE request_id=q.id AND to_stage_id=p_to_stage AND user_id=actor; END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=q.id RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(q.id,actor,v_revision,CASE WHEN p_approved THEN 'request.transition.approved' ELSE 'request.transition.approval_withdrawn' END,jsonb_build_object('from_stage_id',q.stage_id,'to_stage_id',p_to_stage));
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'changed',true,'completion',private.crm_completion_status(p_request,p_to_stage,actor));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition_approval_set(text,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition_approval_set(text,uuid,bigint,uuid,boolean) TO service_role;
CREATE OR REPLACE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[]; v_completion jsonb;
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
 v_completion:=private.crm_completion_guard(p_request,p_to_stage,v_actor);
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new,'completion_mode',v_completion->'mode','completion_confirmed',v_completion->'confirmed','completion_required',v_completion->'required'));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_handoff_many(text,uuid,bigint,uuid,boolean,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;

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
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none'),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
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
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'allowed_roles',coalesce((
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer);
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

CREATE OR REPLACE FUNCTION public.local_crm_request_history(p_token text,p_request uuid,p_limit integer,p_before bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request)
 OR NOT private.crm_has_request_permission(p_token,'history.view',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid history page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('revision',x.revision::text,'action',x.action,'actor_name',x.full_name,'created_at',x.created_at,
 'details',CASE WHEN x.action IN ('request.transitioned','request.transition.approved','request.transition.approval_withdrawn') THEN jsonb_strip_nulls(jsonb_build_object('from_stage_id',x.changed_fields->'from_stage_id','to_stage_id',x.changed_fields->'to_stage_id','completion_mode',x.changed_fields->'completion_mode','completion_confirmed',x.changed_fields->'completion_confirmed','completion_required',x.changed_fields->'completion_required'))
 ELSE '{}'::jsonb END) ORDER BY x.revision DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT e.revision,e.action,e.created_at,e.changed_fields,p.full_name FROM private.crm_request_events e
 JOIN public.profiles p ON p.id=e.actor_id WHERE e.request_id=p_request AND (p_before IS NULL OR e.revision<p_before)
 ORDER BY e.revision DESC LIMIT p_limit+1) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'revision'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_history(text,uuid,integer,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_history(text,uuid,integer,bigint) TO service_role;

-- docs/e4/typed-fields.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.1 typed, version-bound fields. No default grants or field seeds.
CREATE TABLE private.crm_field_definitions (
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id),
 field_key text NOT NULL CHECK(field_key ~ '^[a-z][a-z0-9_]{0,62}$'),
 label text NOT NULL CHECK(length(btrim(label)) BETWEEN 1 AND 120),
 kind text NOT NULL CHECK(kind IN ('text','multiline','integer','decimal','boolean','date','select')),
 position integer NOT NULL CHECK(position BETWEEN 0 AND 99),
 options jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(options)='array'),
 PRIMARY KEY(version_id,field_key), UNIQUE(version_id,position)
);
CREATE TABLE private.crm_field_role_access (
 version_id uuid NOT NULL,field_key text NOT NULL,role_slug text NOT NULL REFERENCES public.app_roles(slug),
 can_edit boolean NOT NULL DEFAULT false,
 PRIMARY KEY(version_id,field_key,role_slug),
 FOREIGN KEY(version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key) ON DELETE CASCADE
);
ALTER TABLE private.crm_requests ADD CONSTRAINT crm_request_id_version_unique UNIQUE(id,version_id);
CREATE TABLE private.crm_request_field_values (
 request_id uuid NOT NULL,version_id uuid NOT NULL,field_key text NOT NULL,value jsonb NOT NULL CHECK(value<>'null'::jsonb),
 PRIMARY KEY(request_id,field_key),
 FOREIGN KEY(request_id,version_id) REFERENCES private.crm_requests(id,version_id),
 FOREIGN KEY(version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key)
);
ALTER TABLE private.crm_field_definitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_field_role_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_request_field_values ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_field_definitions,private.crm_field_role_access,private.crm_request_field_values FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_field_definition_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_field_definitions FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();
CREATE TRIGGER crm_field_role_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_field_role_access FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

-- Canonical JSON values. Integer/decimal values are strings, never JS floats;
-- ISO calendar dates, boolean, plain text, or explicit select option ID.
CREATE FUNCTION private.crm_field_value_valid(p_kind text,p_options jsonb,p_value jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE t text; d date;
BEGIN
 IF p_value IS NULL OR p_value='null'::jsonb THEN RETURN false; END IF;
 IF p_kind='boolean' THEN RETURN jsonb_typeof(p_value)='boolean'; END IF;
 IF jsonb_typeof(p_value)<>'string' THEN RETURN false; END IF;
 t:=p_value#>>'{}';
 CASE p_kind
 WHEN 'text' THEN RETURN length(t) BETWEEN 1 AND 500 AND t !~ '[[:cntrl:]]' AND t ~ '[^[:space:]]';
 WHEN 'multiline' THEN RETURN length(t) BETWEEN 1 AND 10000 AND t ~ '[^[:space:]]';
 WHEN 'integer' THEN RETURN t ~ '^-?(0|[1-9][0-9]{0,17})$' AND t<>'-0';
 WHEN 'decimal' THEN RETURN t ~ '^-?(0|[1-9][0-9]{0,17})([.][0-9]{1,6})?$' AND t !~ '^-0([.]0+)?$';
 WHEN 'date' THEN
  IF t !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RETURN false; END IF;
  BEGIN d:=t::date; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN false; END;
  RETURN to_char(d,'YYYY-MM-DD')=t;
 WHEN 'select' THEN RETURN EXISTS(SELECT 1 FROM jsonb_array_elements(p_options) x WHERE x->>'id'=t);
 ELSE RETURN false;
 END CASE;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_value_valid(text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_value_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f private.crm_field_definitions%ROWTYPE;
BEGIN
 SELECT * INTO f FROM private.crm_field_definitions WHERE version_id=NEW.version_id AND field_key=NEW.field_key;
 IF NOT FOUND OR NOT private.crm_field_value_valid(f.kind,f.options,NEW.value) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_value_guard() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_field_value_typed BEFORE INSERT OR UPDATE ON private.crm_request_field_values FOR EACH ROW EXECUTE FUNCTION private.crm_field_value_guard();
CREATE TRIGGER crm_field_invalidate_approvals AFTER INSERT OR UPDATE OR DELETE ON private.crm_request_field_values FOR EACH ROW EXECUTE FUNCTION private.crm_invalidate_transition_approvals();

CREATE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR jsonb_typeof(f->'options') IS DISTINCT FROM 'array'
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options');
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  pos:=pos+1;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_replace(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO public.app_permissions(key,label,group_name) VALUES('requests.edit_fields','Изменять пользовательские поля заявки','Заявки') ON CONFLICT(key) DO NOTHING;
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields']::text[]; $function$;



CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'allowed_roles',coalesce((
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
 OR (p_graph-ARRAY['stages','transitions','fields'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer);
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) TO service_role;


-- Only explicitly visible fields are serialized. No data or metadata for
-- hidden fields; no implicit field read for owner or assignment.
CREATE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'value',x.value,'editable',editable AND a.can_edit) ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f JOIN private.crm_field_role_access a ON a.version_id=f.version_id AND a.field_key=f.field_key AND a.role_slug=role_id
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id;
 RETURN jsonb_build_object('revision',q.revision::text,'items',items);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_fields(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_fields(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_request_fields_set(p_token text,p_request uuid,p_expected_revision bigint,p_patch jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; old_val jsonb; f private.crm_field_definitions%ROWTYPE; changed_count integer:=0; rev bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) OR NOT private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF jsonb_typeof(p_patch) IS DISTINCT FROM 'object' OR pg_column_size(p_patch)>524288 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_patch)) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 -- Validate and authorize the complete patch before any write.
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit WHERE d.version_id=q.version_id AND d.field_key=k;
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF val<>'null'::jsonb AND NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
 END LOOP;
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT value INTO old_val FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  IF coalesce(old_val,'null'::jsonb)=val THEN CONTINUE; END IF;
  IF val='null'::jsonb THEN DELETE FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  ELSE INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val)
   ON CONFLICT(request_id,field_key) DO UPDATE SET value=excluded.value; END IF;
  changed_count:=changed_count+1;
 END LOOP;
 IF changed_count=0 THEN RETURN jsonb_build_object('id',q.id,'revision',q.revision::text,'changed',false); END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=q.id RETURNING revision INTO rev;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields) VALUES(q.id,actor,rev,'request.custom_fields.updated','{}'::jsonb);
 RETURN jsonb_build_object('id',q.id,'revision',rev::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_fields_set(text,uuid,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_fields_set(text,uuid,bigint,jsonb) TO service_role;

-- docs/e4/required-fields.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.2: configurable admission and per-edge required field sets.
-- Existing versions have no new requirements by default.
ALTER TABLE private.crm_field_definitions ADD COLUMN required_at_create boolean NOT NULL DEFAULT false;
ALTER TABLE private.crm_process_transitions ADD COLUMN required_field_keys text[] NOT NULL DEFAULT ARRAY[]::text[];
ALTER TABLE private.crm_process_transitions ADD CONSTRAINT crm_transition_required_field_keys_bound CHECK(cardinality(required_field_keys)<=100 AND array_position(required_field_keys,NULL) IS NULL);

CREATE FUNCTION private.crm_normalize_required_field_keys(p_keys jsonb)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF jsonb_typeof(p_keys) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid required field list' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_keys)>100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_keys) x WHERE jsonb_typeof(x)<>'string' OR (x#>>'{}') !~ '^[a-z][a-z0-9_]{0,62}$')
 OR jsonb_array_length(p_keys)<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(p_keys) x)
 THEN RAISE EXCEPTION 'Invalid required field list' USING errcode='22023'; END IF;
 RETURN ARRAY(SELECT x FROM jsonb_array_elements_text(p_keys) x ORDER BY x);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_normalize_required_field_keys(jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Presence is a stored typed value. False and zero are valid; blank text
-- and JSON null are not. Required-at-create is an admission rule, not a
-- lifetime NOT NULL constraint. Transition checks use current values.
CREATE FUNCTION private.crm_required_fields_ready(p_request uuid,p_keys text[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT NOT EXISTS(SELECT 1 FROM unnest(p_keys) k WHERE NOT EXISTS(
  SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=p_request AND x.field_key=k))
$f$;
REVOKE ALL ON FUNCTION private.crm_required_fields_ready(uuid,text[]) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_initial_fields_apply(p_token text,p_request uuid,p_values jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; f private.crm_field_definitions%ROWTYPE;
BEGIN
 SELECT * INTO STRICT q FROM private.crm_requests WHERE id=p_request;
 IF jsonb_typeof(p_values) IS DISTINCT FROM 'object' OR pg_column_size(p_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_values))>100 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_values<>'{}'::jsonb AND (
 NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',q.process_id,q.department_id,q.team_id)
 OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',q.process_id,q.department_id,q.team_id))
 THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=private.local_actor(p_token);
 FOR k,val IN SELECT key,value FROM jsonb_each(p_values) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit
  WHERE d.version_id=q.version_id AND d.field_key=k;
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
  INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val);
 END LOOP;
 IF NOT private.crm_required_fields_ready(q.id,ARRAY(SELECT field_key FROM private.crm_field_definitions WHERE version_id=q.version_id AND required_at_create))
 THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_initial_fields_apply(text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Prospective field projection, without creating any temporary request.
CREATE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR NOT EXISTS(SELECT 1 FROM private.crm_field_role_access a WHERE a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit))) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit
 WHERE d.version_id=v_version AND v_can_edit;
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',items);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_field_options(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_field_options(text,uuid,uuid,uuid) TO service_role;
CREATE OR REPLACE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'required_at_create',f.required_at_create,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles','required_at_create'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR (f ? 'required_at_create' AND jsonb_typeof(f->'required_at_create') IS DISTINCT FROM 'boolean')
  OR jsonb_typeof(f->'options') IS DISTINCT FROM 'array'
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options,required_at_create) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options',coalesce((f->>'required_at_create')::boolean,false));
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  pos:=pos+1;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_replace(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'allowed_roles',coalesce((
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
 OR (p_graph-ARRAY['stages','transitions','fields'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(SELECT 1 FROM private.crm_field_role_access a WHERE a.version_id=d.version_id AND a.field_key=d.field_key AND a.can_edit))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) TO service_role;


CREATE FUNCTION private.crm_request_create_fields(p_token text, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[],p_expected_version uuid,p_initial_values jsonb)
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
 IF p_expected_version IS NOT NULL AND p_expected_version IS DISTINCT FROM v_version THEN RAISE EXCEPTION 'Process version changed' USING errcode='40001'; END IF;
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
 PERFORM private.crm_initial_fields_apply(p_token,v_request.id,p_initial_values);
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(v_request.id,v_actor,0,'request.created',CASE WHEN cardinality(p_employees)=0 THEN '["title","description","stage_id"]'::jsonb ELSE jsonb_build_object('fields',jsonb_build_array('title','description','stage_id'),'to_responsible_ids',p_employees) END);
 PERFORM private.crm_wip_check_entry(p_token,v_request.id,NULL,p_wip_reason);
 RETURN jsonb_build_object('id',v_request.id,'number',v_request.number::text,'revision','0','stage_id',v_stage,'stage_responsible_ids',p_employees);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_fields(text,uuid,uuid,uuid,text,text,text,uuid[],uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_request_create_once_fields(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[],p_expected_version uuid,p_initial_values jsonb)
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
 IF jsonb_typeof(p_initial_values) IS DISTINCT FROM 'object' OR pg_column_size(p_initial_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_expected_version IS NOT NULL THEN v_payload:=v_payload||jsonb_build_array('field_version',p_expected_version,'initial_fields',p_initial_values); END IF;
 IF p_expected_version IS NULL AND p_initial_values<>'{}'::jsonb THEN RAISE EXCEPTION 'Field version required' USING errcode='22023'; END IF;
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
  IF p_initial_values<>'{}'::jsonb AND (NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
   OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team)
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_initial_values) k WHERE NOT EXISTS(
    SELECT 1 FROM private.crm_requests q JOIN private.crm_field_role_access a ON a.version_id=q.version_id AND a.field_key=k AND a.can_edit JOIN public.profiles p ON p.role=a.role_slug AND p.id=v_actor WHERE q.id=v_existing.request_id)))
  THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,v_ids,p_expected_version,p_initial_values);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_once_fields(text,uuid,uuid,uuid,uuid,text,text,text,uuid[],uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION private.crm_request_create_many(p_token text,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text,p_employees uuid[])
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees,NULL,'{}'::jsonb) $f$;
CREATE OR REPLACE FUNCTION private.crm_request_create_once_many(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text,p_employees uuid[])
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_create_once_fields(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees,NULL,'{}'::jsonb) $f$;
CREATE FUNCTION public.local_crm_request_create_configured(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_employees uuid[],p_wip_reason text,p_expected_version uuid,p_initial_values jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF p_expected_version IS NULL THEN RAISE EXCEPTION 'Field version required' USING errcode='22023'; END IF;
 RETURN private.crm_request_create_once_fields(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees,p_expected_version,p_initial_values);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_configured(text,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_configured(text,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb) TO service_role;
CREATE OR REPLACE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[]; v_completion jsonb;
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
 IF NOT private.crm_required_fields_ready(p_request,v_edge.required_field_keys) THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 v_completion:=private.crm_completion_guard(p_request,p_to_stage,v_actor);
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new,'completion_mode',v_completion->'mode','completion_confirmed',v_completion->'confirmed','completion_required',v_completion->'required'));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_handoff_many(text,uuid,bigint,uuid,boolean,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;

-- Show only missing fields already visible to this request viewer. Hidden
-- requirements still block the transition, but no hidden key, label or count
-- is returned.
CREATE FUNCTION private.crm_visible_missing_required_fields(p_request uuid,p_keys text[],p_actor uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label) ORDER BY d.position),'[]'::jsonb)
 FROM private.crm_requests q JOIN private.crm_field_definitions d ON d.version_id=q.version_id
 JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key
 JOIN public.profiles p ON p.role=a.role_slug AND p.id=p_actor
 WHERE q.id=p_request AND d.field_key=ANY(p_keys)
 AND NOT EXISTS(SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=q.id AND x.field_key=d.field_key)
$f$;
REVOKE ALL ON FUNCTION private.crm_visible_missing_required_fields(uuid,text[],uuid) FROM PUBLIC,anon,authenticated,service_role;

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
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none'),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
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

-- docs/e4/stage-field-access.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.3: owner-approved stage overrides; absence inherits base role access.
-- Candidate only. No seeds, grants or persistent cloud rollout.
CREATE TABLE private.crm_field_stage_access (
 version_id uuid NOT NULL,field_key text NOT NULL,stage_id uuid NOT NULL,
 role_slug text NOT NULL REFERENCES public.app_roles(slug),
 access_mode text NOT NULL CHECK(access_mode IN ('hidden','read','edit')),
 PRIMARY KEY(version_id,field_key,stage_id,role_slug),
 FOREIGN KEY(version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key) ON DELETE CASCADE,
 FOREIGN KEY(version_id,stage_id) REFERENCES private.crm_process_stages(version_id,id) DEFERRABLE INITIALLY DEFERRED
);
ALTER TABLE private.crm_field_stage_access ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_field_stage_access FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_field_stage_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_field_stage_access FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

CREATE FUNCTION private.crm_effective_field_access(p_version uuid,p_stage uuid,p_key text,p_role text)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(
  (SELECT a.access_mode FROM private.crm_field_stage_access a WHERE a.version_id=p_version AND a.stage_id=p_stage AND a.field_key=p_key AND a.role_slug=p_role),
  (SELECT CASE WHEN a.can_edit THEN 'edit' ELSE 'read' END FROM private.crm_field_role_access a WHERE a.version_id=p_version AND a.field_key=p_key AND a.role_slug=p_role),
  'hidden')
$f$;
REVOKE ALL ON FUNCTION private.crm_effective_field_access(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'required_at_create',f.required_at_create,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'stage_access',coalesce((SELECT jsonb_agg(jsonb_build_object('stage_id',a.stage_id,'role_slug',a.role_slug,'mode',a.access_mode) ORDER BY a.stage_id,a.role_slug) FROM private.crm_field_stage_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;

CREATE OR REPLACE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; a jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles','required_at_create','stage_access'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR (f ? 'required_at_create' AND jsonb_typeof(f->'required_at_create') IS DISTINCT FROM 'boolean')
  OR jsonb_typeof(f->'options') IS DISTINCT FROM 'array'
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  IF f ? 'stage_access' THEN
   IF jsonb_typeof(f->'stage_access') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   IF jsonb_array_length(f->'stage_access')>8192 OR jsonb_array_length(f->'stage_access')<>(SELECT count(DISTINCT (x->>'stage_id',x->>'role_slug')) FROM jsonb_array_elements(f->'stage_access') x) THEN RAISE EXCEPTION 'Duplicate or excessive stage field access' USING errcode='22023'; END IF;
   FOR a IN SELECT value FROM jsonb_array_elements(f->'stage_access') LOOP
    IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR (a-ARRAY['stage_id','role_slug','mode'])<>'{}'::jsonb
      OR jsonb_typeof(a->'stage_id') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'role_slug') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('hidden','read','edit')
      OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=a->>'stage_id')
      OR NOT EXISTS(SELECT 1 FROM public.app_roles ar WHERE ar.slug=a->>'role_slug' AND ar.active AND NOT ar.is_system)
    THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   END LOOP;
  END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options,required_at_create) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options',coalesce((f->>'required_at_create')::boolean,false));
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  INSERT INTO private.crm_field_stage_access(version_id,field_key,stage_id,role_slug,access_mode)
  SELECT p_version,v_key,(x->>'stage_id')::uuid,x->>'role_slug',x->>'mode' FROM jsonb_array_elements(coalesce(f->'stage_access','[]'::jsonb)) x;
  pos:=pos+1;
 END LOOP;
END;
$f$;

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
 OR (p_graph-ARRAY['stages','transitions','fields'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'value',x.value,'editable',editable AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',items);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields_set(p_token text,p_request uuid,p_expected_revision bigint,p_patch jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; old_val jsonb; f private.crm_field_definitions%ROWTYPE; changed_count integer:=0; rev bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) OR NOT private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF jsonb_typeof(p_patch) IS DISTINCT FROM 'object' OR pg_column_size(p_patch)>524288 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_patch)) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 -- Validate and authorize the complete patch before any write.
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d WHERE d.version_id=q.version_id AND d.field_key=k AND private.crm_effective_field_access(d.version_id,q.stage_id,d.field_key,role_id)='edit';
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF val<>'null'::jsonb AND NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
 END LOOP;
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT value INTO old_val FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  IF coalesce(old_val,'null'::jsonb)=val THEN CONTINUE; END IF;
  IF val='null'::jsonb THEN DELETE FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  ELSE INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val)
   ON CONFLICT(request_id,field_key) DO UPDATE SET value=excluded.value; END IF;
  changed_count:=changed_count+1;
 END LOOP;
 IF changed_count=0 THEN RETURN jsonb_build_object('id',q.id,'revision',q.revision::text,'changed',false); END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=q.id RETURNING revision INTO rev;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields) VALUES(q.id,actor,rev,'request.custom_fields.updated','{}'::jsonb);
 RETURN jsonb_build_object('id',q.id,'revision',rev::text,'changed',true);
END;
$f$;

CREATE OR REPLACE FUNCTION private.crm_initial_fields_apply(p_token text,p_request uuid,p_values jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; f private.crm_field_definitions%ROWTYPE;
BEGIN
 SELECT * INTO STRICT q FROM private.crm_requests WHERE id=p_request;
 IF jsonb_typeof(p_values) IS DISTINCT FROM 'object' OR pg_column_size(p_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_values))>100 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_values<>'{}'::jsonb AND (
 NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',q.process_id,q.department_id,q.team_id)
 OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',q.process_id,q.department_id,q.team_id))
 THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=private.local_actor(p_token);
 FOR k,val IN SELECT key,value FROM jsonb_each(p_values) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d WHERE d.version_id=q.version_id AND d.field_key=k AND private.crm_effective_field_access(d.version_id,q.stage_id,d.field_key,role_id)='edit';
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
  INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val);
 END LOOP;
 IF NOT private.crm_required_fields_ready(q.id,ARRAY(SELECT field_key FROM private.crm_field_definitions WHERE version_id=q.version_id AND required_at_create))
 THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',items);
END;
$f$;

CREATE OR REPLACE FUNCTION private.crm_request_create_once_fields(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[],p_expected_version uuid,p_initial_values jsonb)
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
 IF jsonb_typeof(p_initial_values) IS DISTINCT FROM 'object' OR pg_column_size(p_initial_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_expected_version IS NOT NULL THEN v_payload:=v_payload||jsonb_build_array('field_version',p_expected_version,'initial_fields',p_initial_values); END IF;
 IF p_expected_version IS NULL AND p_initial_values<>'{}'::jsonb THEN RAISE EXCEPTION 'Field version required' USING errcode='22023'; END IF;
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
  IF p_initial_values<>'{}'::jsonb AND (NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
   OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team)
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_initial_values) k WHERE NOT EXISTS(
    SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages s ON s.version_id=q.version_id AND s.is_initial JOIN public.profiles p ON p.id=v_actor WHERE q.id=v_existing.request_id AND private.crm_effective_field_access(q.version_id,s.id,k,p.role)='edit')))
  THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,v_ids,p_expected_version,p_initial_values);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_visible_missing_required_fields(p_request uuid,p_keys text[],p_actor uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label) ORDER BY d.position),'[]'::jsonb)
 FROM private.crm_requests q JOIN private.crm_field_definitions d ON d.version_id=q.version_id
 JOIN public.profiles p ON p.id=p_actor
 WHERE q.id=p_request AND d.field_key=ANY(p_keys) AND private.crm_effective_field_access(q.version_id,q.stage_id,d.field_key,p.role)<>'hidden'
 AND NOT EXISTS(SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=q.id AND x.field_key=d.field_key)
$f$;

-- docs/e4/form-layout.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.4a: presentation metadata only, pinned to immutable process versions.
-- No ACL changes and no independent presentation path to hidden values.
ALTER TABLE private.crm_field_definitions
 ADD COLUMN help_text text NOT NULL DEFAULT '' CHECK(length(help_text)<=1000),
 ADD COLUMN detail_section text NOT NULL DEFAULT '' CHECK(length(detail_section)<=120 AND detail_section=btrim(detail_section)),
 ADD COLUMN create_section text CHECK(create_section IS NULL OR (length(create_section)<=120 AND create_section=btrim(create_section))),
 ADD COLUMN create_position integer CHECK(create_position BETWEEN 0 AND 9999);

CREATE OR REPLACE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'required_at_create',f.required_at_create,'help_text',f.help_text,'detail_section',f.detail_section,'create_section',f.create_section,'create_position',f.create_position,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'stage_access',coalesce((SELECT jsonb_agg(jsonb_build_object('stage_id',a.stage_id,'role_slug',a.role_slug,'mode',a.access_mode) ORDER BY a.stage_id,a.role_slug) FROM private.crm_field_stage_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;

CREATE OR REPLACE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; a jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles','required_at_create','stage_access','help_text','detail_section','create_section','create_position'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR (f ? 'required_at_create' AND jsonb_typeof(f->'required_at_create') IS DISTINCT FROM 'boolean')
  OR (f ? 'help_text' AND (jsonb_typeof(f->'help_text') IS DISTINCT FROM 'string' OR length(f->>'help_text')>1000))
  OR (f ? 'detail_section' AND (jsonb_typeof(f->'detail_section') IS DISTINCT FROM 'string' OR length(btrim(f->>'detail_section'))>120))
  OR (f ? 'create_section' AND f->'create_section'<>'null'::jsonb AND (jsonb_typeof(f->'create_section') IS DISTINCT FROM 'string' OR length(btrim(f->>'create_section'))>120))
  OR (f ? 'create_position' AND f->'create_position'<>'null'::jsonb AND (jsonb_typeof(f->'create_position') IS DISTINCT FROM 'number' OR (f->>'create_position') !~ '^(0|[1-9][0-9]{0,3})$'))
  OR jsonb_typeof(f->'options') IS DISTINCT FROM 'array'
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  IF f ? 'stage_access' THEN
   IF jsonb_typeof(f->'stage_access') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   IF jsonb_array_length(f->'stage_access')>8192 OR jsonb_array_length(f->'stage_access')<>(SELECT count(DISTINCT (x->>'stage_id',x->>'role_slug')) FROM jsonb_array_elements(f->'stage_access') x) THEN RAISE EXCEPTION 'Duplicate or excessive stage field access' USING errcode='22023'; END IF;
   FOR a IN SELECT value FROM jsonb_array_elements(f->'stage_access') LOOP
    IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR (a-ARRAY['stage_id','role_slug','mode'])<>'{}'::jsonb
      OR jsonb_typeof(a->'stage_id') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'role_slug') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('hidden','read','edit')
      OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=a->>'stage_id')
      OR NOT EXISTS(SELECT 1 FROM public.app_roles ar WHERE ar.slug=a->>'role_slug' AND ar.active AND NOT ar.is_system)
    THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   END LOOP;
  END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options,required_at_create,help_text,detail_section,create_section,create_position) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options',coalesce((f->>'required_at_create')::boolean,false),coalesce(f->>'help_text',''),btrim(coalesce(f->>'detail_section','')),btrim(f->>'create_section'),(f->>'create_position')::integer);
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  INSERT INTO private.crm_field_stage_access(version_id,field_key,stage_id,role_slug,access_mode)
  SELECT p_version,v_key,(x->>'stage_id')::uuid,x->>'role_slug',x->>'mode' FROM jsonb_array_elements(coalesce(f->'stage_access','[]'::jsonb)) x;
  pos:=pos+1;
 END LOOP;
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'help_text',f.help_text,'section',f.detail_section,'value',x.value,'editable',editable AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',items);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'help_text',d.help_text,'section',coalesce(d.create_section,d.detail_section),'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY coalesce(d.create_position,d.position),d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',items);
END;
$f$;

-- docs/e4/form-tabs.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.4b explicit versioned form layouts. No new authorization or field suppression.
ALTER TABLE private.crm_process_versions ADD COLUMN form_layout jsonb NOT NULL DEFAULT '{}'::jsonb CHECK(jsonb_typeof(form_layout)='object');

CREATE FUNCTION private.crm_validate_form_layout(p_version uuid,p_layout jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE context text; tabs jsonb; t jsonb; s jsonb; k jsonb; tab_ids text[]; section_ids text[]; field_keys text[];
BEGIN
 IF jsonb_typeof(p_layout) IS DISTINCT FROM 'object' OR (p_layout-ARRAY['detail','create'])<>'{}'::jsonb OR pg_column_size(p_layout)>131072
 THEN RAISE EXCEPTION 'Invalid form layout' USING errcode='22023'; END IF;
 FOR context,tabs IN SELECT key,value FROM jsonb_each(p_layout) LOOP
  IF jsonb_typeof(tabs) IS DISTINCT FROM 'array' OR jsonb_array_length(tabs)>20 THEN RAISE EXCEPTION 'Invalid form tabs' USING errcode='22023';END IF;
  tab_ids:=ARRAY[]::text[];section_ids:=ARRAY[]::text[];field_keys:=ARRAY[]::text[];
  FOR t IN SELECT value FROM jsonb_array_elements(tabs) LOOP
   IF jsonb_typeof(t) IS DISTINCT FROM 'object' OR (t-ARRAY['id','label','sections'])<>'{}'::jsonb
    OR jsonb_typeof(t->'id') IS DISTINCT FROM 'string' OR t->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(t->'label') IS DISTINCT FROM 'string' OR length(btrim(t->>'label')) NOT BETWEEN 1 AND 120
    OR jsonb_typeof(t->'sections') IS DISTINCT FROM 'array' OR t->>'id'=ANY(tab_ids)
   THEN RAISE EXCEPTION 'Invalid form tab' USING errcode='22023'; END IF;
   tab_ids:=array_append(tab_ids,t->>'id');
   IF jsonb_array_length(t->'sections')>50 THEN RAISE EXCEPTION 'Too many form sections' USING errcode='22023';END IF;
   FOR s IN SELECT value FROM jsonb_array_elements(t->'sections') LOOP
    IF jsonb_typeof(s) IS DISTINCT FROM 'object' OR (s-ARRAY['id','label','field_keys'])<>'{}'::jsonb
     OR jsonb_typeof(s->'id') IS DISTINCT FROM 'string' OR s->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
     OR jsonb_typeof(s->'label') IS DISTINCT FROM 'string' OR length(btrim(s->>'label')) NOT BETWEEN 1 AND 120
     OR jsonb_typeof(s->'field_keys') IS DISTINCT FROM 'array' OR s->>'id'=ANY(section_ids)
    THEN RAISE EXCEPTION 'Invalid form section' USING errcode='22023'; END IF;
    section_ids:=array_append(section_ids,s->>'id');
    IF cardinality(section_ids)>50 OR jsonb_array_length(s->'field_keys')>100 THEN RAISE EXCEPTION 'Too many form sections or fields' USING errcode='22023';END IF;
    FOR k IN SELECT value FROM jsonb_array_elements(s->'field_keys') LOOP
     IF jsonb_typeof(k) IS DISTINCT FROM 'string' OR (k#>>'{}')=ANY(field_keys)
      OR NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=p_version AND d.field_key=k#>>'{}')
     THEN RAISE EXCEPTION 'Unknown or duplicate form field' USING errcode='22023';END IF;
     field_keys:=array_append(field_keys,k#>>'{}');
    END LOOP;
   END LOOP;
  END LOOP;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_form_layout(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Apply presentation only to the already-authorized field projection. Never read field values here.
CREATE FUNCTION private.crm_apply_form_layout(p_layout jsonb,p_context text,p_items jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE t jsonb; s jsonb; k text; item jsonb; result jsonb:='[]'::jsonb; assigned text[]:=ARRAY[]::text[];
BEGIN
 IF NOT (p_layout ? p_context) THEN RETURN p_items; END IF;
 FOR t IN SELECT value FROM jsonb_array_elements(p_layout->p_context) LOOP
  FOR s IN SELECT value FROM jsonb_array_elements(t->'sections') LOOP
   FOR k IN SELECT value FROM jsonb_array_elements_text(s->'field_keys') LOOP
    SELECT x INTO item FROM jsonb_array_elements(p_items) x WHERE x->>'key'=k;
    IF FOUND THEN
     result:=result||jsonb_build_array(item||jsonb_build_object('tab_id',t->>'id','tab_label',btrim(t->>'label'),'section_id',s->>'id','section',btrim(s->>'label')));
     assigned:=array_append(assigned,k);
    END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 -- Unassigned fields remain reachable; presentation cannot suppress required fields.
 FOR item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
  IF NOT ((item->>'key')=ANY(assigned)) THEN
   result:=result||jsonb_build_array(item||jsonb_build_object('section',''));
  END IF;
 END LOOP;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_apply_form_layout(jsonb,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),'form_layout',v.form_layout,
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;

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
 OR (p_graph-ARRAY['stages','transitions','fields','form_layout'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 IF p_graph ? 'form_layout' THEN
  PERFORM private.crm_validate_form_layout(v_version,p_graph->'form_layout');
  UPDATE private.crm_process_versions SET form_layout=p_graph->'form_layout' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_form_layout(v_version,(SELECT form_layout FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'help_text',f.help_text,'section',f.detail_section,'value',x.value,'editable',editable AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=q.version_id),'detail',items));
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'help_text',d.help_text,'section',coalesce(d.create_section,d.detail_section),'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY coalesce(d.create_position,d.position),d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=v_version),'create',items));
END;
$f$;

-- docs/e4/field-conditions.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.5a: typed AND conditions per versioned transition. No executable expressions.
ALTER TABLE private.crm_process_transitions ADD COLUMN field_conditions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(field_conditions)='array');

CREATE FUNCTION private.crm_condition_compare(p_kind text,p_left jsonb,p_right jsonb)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE l text:=p_left#>>'{}';r text:=p_right#>>'{}';
BEGIN
 IF p_kind IN ('integer','decimal') THEN
  RETURN CASE WHEN l::numeric<r::numeric THEN -1 WHEN l::numeric>r::numeric THEN 1 ELSE 0 END;
 ELSIF p_kind='date' THEN
  RETURN CASE WHEN l::date<r::date THEN -1 WHEN l::date>r::date THEN 1 ELSE 0 END;
 END IF;
 RETURN CASE WHEN p_left=p_right THEN 0 ELSE 1 END;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_condition_compare(text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_field_conditions(p_version uuid,p_conditions jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE c jsonb; d private.crm_field_definitions%ROWTYPE; op text; operand jsonb;
BEGIN
 IF jsonb_typeof(p_conditions) IS DISTINCT FROM 'array' OR jsonb_array_length(p_conditions)>50 OR pg_column_size(p_conditions)>65536
 THEN RAISE EXCEPTION 'Invalid field conditions' USING errcode='22023';END IF;
 FOR c IN SELECT value FROM jsonb_array_elements(p_conditions) LOOP
  IF jsonb_typeof(c) IS DISTINCT FROM 'object' OR (c-ARRAY['field_key','op','value','upper'])<>'{}'::jsonb
   OR jsonb_typeof(c->'field_key') IS DISTINCT FROM 'string' OR jsonb_typeof(c->'op') IS DISTINCT FROM 'string'
  THEN RAISE EXCEPTION 'Invalid field condition' USING errcode='22023';END IF;
  SELECT * INTO d FROM private.crm_field_definitions WHERE version_id=p_version AND field_key=c->>'field_key';
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown condition field' USING errcode='22023';END IF;
  op:=c->>'op';
  IF op IN ('present','absent') THEN
   IF c ? 'value' OR c ? 'upper' THEN RAISE EXCEPTION 'Unexpected condition operand' USING errcode='22023';END IF;
   CONTINUE;
  END IF;
  IF op NOT IN ('eq','neq','gt','gte','lt','lte','between','contains','in')
   OR (op IN ('gt','gte','lt','lte','between') AND d.kind NOT IN ('integer','decimal','date'))
   OR (op='contains' AND d.kind NOT IN ('text','multiline'))
   OR (op='in' AND d.kind<>'select')
   OR (op='neq' AND d.kind='boolean')
   OR (op<>'between' AND c ? 'upper')
  THEN RAISE EXCEPTION 'Invalid operator for field type' USING errcode='22023';END IF;
  IF op='in' THEN
   IF jsonb_typeof(c->'value') IS DISTINCT FROM 'array' OR jsonb_array_length(c->'value') NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid condition list' USING errcode='22023';END IF;
   FOR operand IN SELECT value FROM jsonb_array_elements(c->'value') LOOP
    IF NOT private.crm_field_value_valid(d.kind,d.options,operand) THEN RAISE EXCEPTION 'Invalid condition operand' USING errcode='22023';END IF;
   END LOOP;
   IF jsonb_array_length(c->'value')<>(SELECT count(DISTINCT value) FROM jsonb_array_elements(c->'value')) THEN RAISE EXCEPTION 'Duplicate condition operand' USING errcode='22023';END IF;
  ELSE
   IF NOT private.crm_field_value_valid(d.kind,d.options,c->'value') THEN RAISE EXCEPTION 'Invalid condition operand' USING errcode='22023';END IF;
   IF op='between' THEN
    IF NOT private.crm_field_value_valid(d.kind,d.options,c->'upper') OR private.crm_condition_compare(d.kind,c->'value',c->'upper')>0 THEN RAISE EXCEPTION 'Invalid condition range' USING errcode='22023';END IF;
   END IF;
  END IF;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_field_conditions(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_conditions_ready(p_request uuid,p_conditions jsonb)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE c jsonb; d private.crm_field_definitions%ROWTYPE; actual jsonb; op text; cmp integer; version uuid;
BEGIN
 SELECT version_id INTO version FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND THEN RETURN false;END IF;
 FOR c IN SELECT value FROM jsonb_array_elements(p_conditions) LOOP
  SELECT * INTO d FROM private.crm_field_definitions WHERE version_id=version AND field_key=c->>'field_key';
  IF NOT FOUND THEN RETURN false;END IF;
  SELECT value INTO actual FROM private.crm_request_field_values WHERE request_id=p_request AND version_id=version AND field_key=d.field_key;
  op:=c->>'op';
  IF op='absent' THEN IF actual IS NOT NULL THEN RETURN false;END IF;CONTINUE;END IF;
  IF actual IS NULL THEN RETURN false;END IF;
  IF op='present' THEN CONTINUE;END IF;
  IF op='contains' THEN
   IF strpos(actual#>>'{}',c->'value'#>>'{}')=0 THEN RETURN false;END IF;
  ELSIF op='in' THEN
   IF NOT ((c->'value') @> jsonb_build_array(actual)) THEN RETURN false;END IF;
  ELSE
   cmp:=private.crm_condition_compare(d.kind,actual,c->'value');
   IF NOT coalesce(CASE op WHEN 'eq' THEN cmp=0 WHEN 'neq' THEN cmp<>0 WHEN 'gt' THEN cmp>0 WHEN 'gte' THEN cmp>=0 WHEN 'lt' THEN cmp<0 WHEN 'lte' THEN cmp<=0 WHEN 'between' THEN cmp>=0 AND private.crm_condition_compare(d.kind,actual,c->'upper')<=0 ELSE false END,false) THEN RETURN false;END IF;
  END IF;
 END LOOP;
 RETURN true;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_conditions_ready(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),'form_layout',v.form_layout,
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'field_conditions',e.field_conditions,'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;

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
 OR (p_graph-ARRAY['stages','transitions','fields','form_layout'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys','field_conditions'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys,field_conditions)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)),
   coalesce(v_e->'field_conditions',(SELECT old_edge->'field_conditions' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 PERFORM private.crm_validate_field_conditions(v_version,t.field_conditions) FROM private.crm_process_transitions t WHERE t.version_id=v_version;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 IF p_graph ? 'form_layout' THEN
  PERFORM private.crm_validate_form_layout(v_version,p_graph->'form_layout');
  UPDATE private.crm_process_versions SET form_layout=p_graph->'form_layout' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_form_layout(v_version,(SELECT form_layout FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;

CREATE OR REPLACE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[]; v_completion jsonb;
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
 IF NOT private.crm_required_fields_ready(p_request,v_edge.required_field_keys) THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 IF NOT private.crm_field_conditions_ready(p_request,v_edge.field_conditions) THEN RAISE EXCEPTION 'Field conditions not satisfied' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 v_completion:=private.crm_completion_guard(p_request,p_to_stage,v_actor);
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new,'completion_mode',v_completion->'mode','completion_confirmed',v_completion->'confirmed','completion_required',v_completion->'required'));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;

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
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none'),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) OR NOT private.crm_field_conditions_ready(q.id,e.field_conditions) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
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

-- docs/e4/condition-groups.candidate.sql @ 726b4e41dc7d565aecd9f0bd42632980ccb88885
-- E4.5b: mandatory flat AND conditions plus optional OR of nonempty AND groups.
-- Existing conditions never become optional merely by adding a group.
ALTER TABLE private.crm_process_transitions ADD COLUMN field_condition_groups jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(field_condition_groups)='array');

CREATE FUNCTION private.crm_validate_field_condition_groups(p_version uuid,p_common jsonb,p_groups jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE g jsonb; total integer;
BEGIN
 PERFORM private.crm_validate_field_conditions(p_version,p_common);
 IF jsonb_typeof(p_groups) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid condition groups' USING errcode='22023';END IF;
 IF jsonb_array_length(p_groups)>10 OR pg_column_size(p_groups)+pg_column_size(p_common)>65536 THEN RAISE EXCEPTION 'Condition group limit exceeded' USING errcode='22023';END IF;
 total:=jsonb_array_length(p_common);
 FOR g IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
  IF jsonb_typeof(g) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid condition group' USING errcode='22023';END IF;
  IF jsonb_array_length(g)=0 THEN RAISE EXCEPTION 'Empty condition group' USING errcode='22023';END IF;
  total:=total+jsonb_array_length(g);
  IF total>50 THEN RAISE EXCEPTION 'Condition count exceeded' USING errcode='22023';END IF;
  PERFORM private.crm_validate_field_conditions(p_version,g);
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_field_condition_groups(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_condition_groups_ready(p_request uuid,p_common jsonb,p_groups jsonb)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE g jsonb;
BEGIN
 IF NOT private.crm_field_conditions_ready(p_request,p_common) THEN RETURN false;END IF;
 IF jsonb_typeof(p_groups) IS DISTINCT FROM 'array' THEN RETURN false;END IF;
 IF jsonb_array_length(p_groups)=0 THEN RETURN true;END IF;
 FOR g IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
  IF jsonb_typeof(g) IS DISTINCT FROM 'array' THEN RETURN false;END IF;
  IF jsonb_array_length(g)=0 THEN RETURN false;END IF;
 END LOOP;
 FOR g IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
  IF private.crm_field_conditions_ready(p_request,g) THEN RETURN true;END IF;
 END LOOP;
 RETURN false;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_condition_groups_ready(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),'form_layout',v.form_layout,
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'field_conditions',e.field_conditions,'field_condition_groups',e.field_condition_groups,'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;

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
 OR (p_graph-ARRAY['stages','transitions','fields','form_layout'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys','field_conditions','field_condition_groups'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
  IF v_e ? 'field_condition_groups' AND jsonb_typeof(v_e->'field_condition_groups') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid condition groups' USING errcode='22023'; END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys,field_conditions,field_condition_groups)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)),
   coalesce(v_e->'field_conditions',(SELECT old_edge->'field_conditions' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb),
   coalesce(v_e->'field_condition_groups',(SELECT old_edge->'field_condition_groups' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 PERFORM private.crm_validate_field_condition_groups(v_version,t.field_conditions,t.field_condition_groups) FROM private.crm_process_transitions t WHERE t.version_id=v_version;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 IF p_graph ? 'form_layout' THEN
  PERFORM private.crm_validate_form_layout(v_version,p_graph->'form_layout');
  UPDATE private.crm_process_versions SET form_layout=p_graph->'form_layout' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_form_layout(v_version,(SELECT form_layout FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;

CREATE OR REPLACE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[]; v_completion jsonb;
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
 IF NOT private.crm_required_fields_ready(p_request,v_edge.required_field_keys) THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 IF NOT private.crm_field_condition_groups_ready(p_request,v_edge.field_conditions,v_edge.field_condition_groups) THEN RAISE EXCEPTION 'Field conditions not satisfied' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 v_completion:=private.crm_completion_guard(p_request,p_to_stage,v_actor);
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new,'completion_mode',v_completion->'mode','completion_confirmed',v_completion->'confirmed','completion_required',v_completion->'required'));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;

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
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none'),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) OR NOT private.crm_field_condition_groups_ready(q.id,e.field_conditions,e.field_condition_groups) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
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

-- docs/e5/admin-audit.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 61ec76e40644bceef9440d1124cd4e926d8f8c0f
-- E5.4a: owner-only metadata audit feed. Never project previous/current JSON.
CREATE FUNCTION public.local_crm_admin_audit_list(p_token text,p_before_revision bigint DEFAULT NULL,p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint; v_items jsonb; v_next text;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before_revision IS NOT NULL AND p_before_revision<1) THEN
  RAISE EXCEPTION 'Invalid audit pagination' USING errcode='22023';
 END IF;
 WITH page AS (
  SELECT a.revision,a.created_at,a.action,
    CASE WHEN a.action IN ('role.rename','role.create','e1.task_grant.set','org.unit.save','employee.role.set','employee.create','employee.active.set','process.draft.save','process.publish','transition.access.set','e1.membership.set','transition.rules.set','board.save','board.display.set','board.audience.set','board.shared_view.save','board.shared_view.archive','wip.rule.save','system.settings.save','system.module.set')
      AND a.subject ~ '^[A-Za-z0-9_.:-]{1,160}$' THEN a.subject ELSE NULL END AS subject
  FROM private.e1_admin_audit a
  WHERE a.revision<=v_revision AND (p_before_revision IS NULL OR a.revision<p_before_revision)
  ORDER BY a.revision DESC LIMIT p_limit+1
 ), visible AS (SELECT * FROM page ORDER BY revision DESC LIMIT p_limit)
 SELECT coalesce(jsonb_agg(jsonb_build_object('revision',revision::text,'created_at',created_at,'action',action,'subject',subject) ORDER BY revision DESC),'[]'::jsonb),
   CASE WHEN (SELECT count(*) FROM page)>p_limit THEN min(revision)::text ELSE NULL END
 INTO v_items,v_next FROM visible;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'items',v_items,'next_before_revision',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_admin_audit_list(text,bigint,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_admin_audit_list(text,bigint,integer) TO service_role;

-- docs/e5/system-settings.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 7a7f953eb1fcd3d1f3e4f5c6f0a1144ad11f239c
-- E5.5a: system-wide presentation settings, separate from permissions.
-- Do not seed roles, grants, sessions, or organization records.
CREATE TABLE private.crm_system_settings (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 app_name text NOT NULL DEFAULT 'CRM' CHECK(length(app_name) BETWEEN 1 AND 80 AND app_name=btrim(app_name) AND app_name !~ '[[:cntrl:]]'),
 timezone text NOT NULL DEFAULT 'UTC' CHECK(length(timezone) BETWEEN 1 AND 100),
 show_legacy_tasks boolean NOT NULL DEFAULT true,
 show_catalog boolean NOT NULL DEFAULT true,
 show_storage boolean NOT NULL DEFAULT true,
 show_analytics boolean NOT NULL DEFAULT true
);
ALTER TABLE private.crm_system_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_system_settings FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO private.crm_system_settings(singleton) VALUES(true);
CREATE FUNCTION private.crm_system_settings_snapshot()
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('app_name',s.app_name,'timezone',s.timezone,'navigation',jsonb_build_object(
 'legacy_tasks',s.show_legacy_tasks,'catalog',s.show_catalog,'storage',s.show_storage,'analytics',s.show_analytics))
 FROM private.crm_system_settings s WHERE singleton
$f$;
REVOKE ALL ON FUNCTION private.crm_system_settings_snapshot() FROM PUBLIC,anon,authenticated,service_role;
-- Authenticated presentation projection: no revision, grants, organization or other secrets.
CREATE FUNCTION public.local_crm_system_settings_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 RETURN private.crm_system_settings_snapshot();
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_get(text) TO service_role;
CREATE FUNCTION public.local_crm_system_settings_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN private.crm_system_settings_snapshot()||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_admin_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_admin_get(text) TO service_role;
-- Pure validation and normalization, reusable in isolated SQL checks.
CREATE FUNCTION private.crm_normalize_system_settings(p_settings jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE v_name text;v_zone text;v_nav jsonb;
BEGIN
 IF jsonb_typeof(p_settings) IS DISTINCT FROM 'object' OR pg_column_size(p_settings)>4096 THEN RAISE EXCEPTION 'Invalid settings' USING errcode='22023'; END IF;
 IF NOT (p_settings ?& ARRAY['app_name','timezone','navigation']) OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_settings) k WHERE k NOT IN ('app_name','timezone','navigation'))
 OR jsonb_typeof(p_settings->'app_name') IS DISTINCT FROM 'string' OR jsonb_typeof(p_settings->'timezone') IS DISTINCT FROM 'string'
 THEN RAISE EXCEPTION 'Invalid settings fields' USING errcode='22023'; END IF;
 v_name:=btrim(p_settings->>'app_name'); v_zone:=p_settings->>'timezone'; v_nav:=p_settings->'navigation';
 IF length(v_name) NOT BETWEEN 1 AND 80 OR v_name ~ '[[:cntrl:]]' OR length(v_zone) NOT BETWEEN 1 AND 100
 OR NOT (v_zone='UTC' OR v_zone ~ '^[A-Za-z_+-]+(/[A-Za-z0-9_+-]+)+$')
 OR v_zone LIKE 'posix/%' OR v_zone LIKE 'right/%'
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=v_zone)
 THEN RAISE EXCEPTION 'Invalid name or timezone' USING errcode='22023';END IF;
 IF jsonb_typeof(v_nav) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid navigation' USING errcode='22023';END IF;
 IF NOT(v_nav ?& ARRAY['legacy_tasks','catalog','storage','analytics']) OR EXISTS(SELECT 1 FROM jsonb_each(v_nav) e WHERE e.key NOT IN ('legacy_tasks','catalog','storage','analytics') OR jsonb_typeof(e.value)<>'boolean')
 THEN RAISE EXCEPTION 'Invalid navigation flags' USING errcode='22023';END IF;
 RETURN jsonb_build_object('app_name',v_name,'timezone',v_zone,'navigation',v_nav);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_normalize_system_settings(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_system_settings_save(p_token text,p_expected_revision bigint,p_settings jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_name text; v_zone text; v_nav jsonb; v_old jsonb; v_new jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 p_settings:=private.crm_normalize_system_settings(p_settings);
 v_name:=p_settings->>'app_name';v_zone:=p_settings->>'timezone';v_nav:=p_settings->'navigation';
 v_old:=private.crm_system_settings_snapshot();
 UPDATE private.crm_system_settings SET app_name=v_name,timezone=v_zone,show_legacy_tasks=(v_nav->>'legacy_tasks')::boolean,show_catalog=(v_nav->>'catalog')::boolean,show_storage=(v_nav->>'storage')::boolean,show_analytics=(v_nav->>'analytics')::boolean WHERE singleton;
 v_new:=private.crm_system_settings_snapshot();
 v_revision:=p_expected_revision;
 IF v_new IS DISTINCT FROM v_old THEN v_revision:=private.e1_admin_record(v_actor,'system.settings.save','system',v_old,v_new);END IF;
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_system_settings_save(text,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_system_settings_save(text,bigint,jsonb) TO service_role;

-- docs/e5/module-availability.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 6cd9f874b6cd85b25329e636cafbe3dc32c53463
-- E5.5b first independently enforceable module: canonical analytics.
-- Legacy navigation flags remain presentation-only. No permission grants.
CREATE TABLE private.crm_module_availability (
 module_key text PRIMARY KEY CHECK(module_key IN ('canonical_analytics')),
 enabled boolean NOT NULL DEFAULT true
);
ALTER TABLE private.crm_module_availability ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_module_availability FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO private.crm_module_availability(module_key,enabled) VALUES('canonical_analytics',true);
CREATE FUNCTION private.crm_module_is_enabled(p_key text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT coalesce((SELECT enabled FROM private.crm_module_availability WHERE module_key=p_key),false) $f$;
REVOKE ALL ON FUNCTION private.crm_module_is_enabled(text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.local_crm_module_availability_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 RETURN jsonb_build_object('canonical_analytics',private.crm_module_is_enabled('canonical_analytics'));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_availability_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_availability_get(text) TO service_role;
CREATE FUNCTION public.local_crm_module_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE rev bigint;
BEGIN
 SELECT revision INTO rev FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,rev);
 RETURN jsonb_build_object('configuration_revision',rev::text,'canonical_analytics',private.crm_module_is_enabled('canonical_analytics'));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_admin_get(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_admin_get(text) TO service_role;
CREATE FUNCTION public.local_crm_module_admin_set(p_token text,p_expected_revision bigint,p_key text,p_enabled boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid;old boolean;rev bigint;
BEGIN
 actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_key IS DISTINCT FROM 'canonical_analytics' OR p_enabled IS NULL THEN RAISE EXCEPTION 'Unsupported module' USING errcode='22023';END IF;
 SELECT enabled INTO STRICT old FROM private.crm_module_availability WHERE module_key=p_key FOR UPDATE;
 rev:=p_expected_revision;
 IF old IS DISTINCT FROM p_enabled THEN
  UPDATE private.crm_module_availability SET enabled=p_enabled WHERE module_key=p_key;
  rev:=private.e1_admin_record(actor,'system.module.set',p_key,jsonb_build_object('enabled',old),jsonb_build_object('enabled',p_enabled));
 END IF;
 RETURN jsonb_build_object('configuration_revision',rev::text,'canonical_analytics',p_enabled);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_module_admin_set(text,bigint,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_module_admin_set(text,bigint,text,boolean) TO service_role;

-- docs/e6/analytics-overview.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 6516c89febf42581be1c1942c83451c5aa9c7300
-- E6.1/2a: first canonical analytics, only current request visibility.
-- All metrics are a creation-date cohort; not historical snapshots or SLA.
CREATE FUNCTION private.crm_analytics_period(p_from date,p_until date,p_zone text)
RETURNS tstzrange LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF p_from IS NULL OR p_until IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_until)
 OR p_from<date '2000-01-01' OR p_until>date '2101-01-01'
 OR p_until<=p_from OR p_until-p_from>366 OR p_zone IS NULL
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=p_zone)
 THEN RAISE EXCEPTION 'Invalid analytics period' USING errcode='22023';END IF;
 RETURN tstzrange(p_from::timestamp AT TIME ZONE p_zone,p_until::timestamp AT TIME ZONE p_zone,'[)');
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_period(date,date,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_catalog(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 RETURN '{"version":1,"permission":"tasks.view_details","metrics":[{"key":"created","unit":"count","basis":"creation_cohort"},{"key":"open_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"terminal_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"created_by_day","unit":"count","basis":"creation_date_in_system_timezone"},{"key":"stage_distribution","unit":"count","basis":"current_versioned_stage_of_creation_cohort"}],"max_days":366,"max_stage_groups":200}'::jsonb;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_catalog(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_catalog(text) TO service_role;

CREATE FUNCTION public.local_crm_analytics_overview(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; result jsonb; group_count bigint;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 WITH visible AS MATERIALIZED (
  SELECT q.process_id,q.version_id,q.stage_id,s.name AS stage_name,s.is_terminal,
   (q.created_at AT TIME ZONE zone)::date AS created_day
  FROM private.crm_requests q
  JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period)
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id)
 ), stage_counts AS (
  SELECT process_id,version_id,stage_id,stage_name,is_terminal,count(*) AS total
  FROM visible GROUP BY process_id,version_id,stage_id,stage_name,is_terminal
 ), daily AS (
  SELECT created_day,count(*) AS total FROM visible GROUP BY created_day
 ), days AS (
  SELECT p_from+i AS day FROM generate_series(0,p_until-p_from-1) i
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',statement_timestamp(),
  'created',(SELECT count(*)::text FROM visible),
  'open_now',(SELECT count(*)::text FROM visible WHERE NOT is_terminal),
  'terminal_now',(SELECT count(*)::text FROM visible WHERE is_terminal),
  'created_by_day',(SELECT jsonb_agg(jsonb_build_object('day',d.day,'count',coalesce(x.total,0)::text) ORDER BY d.day) FROM days d LEFT JOIN daily x ON x.created_day=d.day),
  'stage_distribution',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'terminal',s.is_terminal,'count',s.total::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_counts ORDER BY process_id,version_id,stage_id LIMIT 200) s
   JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_counts) INTO result,group_count;
 IF group_count>200 THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_overview(text,date,date,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_overview(text,date,date,uuid) TO service_role;

-- docs/e6/analytics-flow.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / ec473d92abe0789d2d469062502d42499c04397e
-- E6.2b: historical flow metrics. Existing history is not rewritten.
ALTER TABLE private.crm_request_events ALTER COLUMN created_at SET DEFAULT clock_timestamp();
CREATE INDEX crm_events_flow_period_idx ON private.crm_request_events(created_at,request_id) WHERE action='request.transitioned';
CREATE INDEX crm_requests_creation_period_idx ON private.crm_requests(created_at,process_id);
-- Complement date-first paths for selective process and request-history probes.
CREATE INDEX crm_requests_process_creation_idx ON private.crm_requests(process_id,created_at);
CREATE INDEX crm_events_flow_request_period_idx ON private.crm_request_events(request_id,created_at) WHERE action='request.transitioned';

-- Pure chronological reconstruction. No table access or user-controlled SQL.
-- Input events must be ordered by revision, not timestamp. Non-flow events are
-- omitted by the caller, but the caller checks the complete revision sequence.
CREATE FUNCTION private.crm_flow_intervals(p_initial text,p_current text,p_created timestamptz,p_events jsonb,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' SET timezone='UTC'
AS $f$
DECLARE e jsonb; stage text:=p_initial; entered timestamptz:=p_created; departed timestamptz; prev_rev bigint:=0; rev bigint; intervals jsonb:='[]';
BEGIN
 IF p_initial IS NULL OR p_current IS NULL OR p_created IS NULL OR p_as_of IS NULL OR p_created>p_as_of
 OR jsonb_typeof(p_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_events)>10000 THEN RETURN NULL;END IF;
 FOR e IN SELECT value FROM jsonb_array_elements(p_events) LOOP
  IF jsonb_typeof(e) IS DISTINCT FROM 'object' OR jsonb_typeof(e->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(e->'to') IS DISTINCT FROM 'string'
   OR jsonb_typeof(e->'at') IS DISTINCT FROM 'string' OR jsonb_typeof(e->'revision') IS DISTINCT FROM 'number' THEN RETURN NULL;END IF;
  rev:=(e->>'revision')::bigint; departed:=(e->>'at')::timestamptz;
  IF rev<=prev_rev OR e->>'from' IS DISTINCT FROM stage OR e->>'to'=stage OR departed<entered OR departed>p_as_of THEN RETURN NULL;END IF;
  intervals:=intervals||jsonb_build_array(jsonb_build_object('revision',rev,'stage_id',stage,'entered',entered,'departed',departed,'to_stage_id',e->>'to','seconds',extract(epoch FROM departed-entered)));
  prev_rev:=rev; stage:=e->>'to'; entered:=departed;
 END LOOP;
 IF stage IS DISTINCT FROM p_current THEN RETURN NULL;END IF;
 RETURN intervals;
EXCEPTION WHEN invalid_text_representation OR invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range THEN RETURN NULL;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_flow_intervals(text,text,timestamptz,jsonb,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_flow(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 -- First bound candidate requests. Never truncate returned statistics silently.
 WITH ids AS MATERIALIZED (
  SELECT DISTINCT e.request_id FROM private.crm_request_events e JOIN private.crm_requests q ON q.id=e.request_id
  WHERE e.action='request.transitioned' AND e.created_at>=lower(period) AND e.created_at<upper(period) AND e.created_at<=cutoff
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id)
   AND private.crm_has_request_permission(p_token,'history.view',q.id)
  LIMIT 1001
 ), histories AS MATERIALIZED (
  SELECT q.id,q.process_id,q.version_id,q.created_at,q.stage_id,q.revision,i.id AS initial_stage,
    h.total,h.min_rev,h.max_rev,h.valid_creation,h.valid_stages,h.flow_count,h.events
  FROM ids JOIN private.crm_requests q ON q.id=ids.request_id
  JOIN private.crm_process_stages i ON i.version_id=q.version_id AND i.is_initial
  CROSS JOIN LATERAL (
   SELECT count(*) AS total,min(e.revision) AS min_rev,max(e.revision) AS max_rev,
    count(*) FILTER(WHERE e.revision=0 AND e.action='request.created')=1 AS valid_creation,
    coalesce(bool_and(CASE WHEN e.action='request.transitioned' THEN EXISTS(
     SELECT 1 FROM private.crm_process_transitions t WHERE t.version_id=q.version_id AND t.from_stage_id::text=e.changed_fields->>'from_stage_id' AND t.to_stage_id::text=e.changed_fields->>'to_stage_id'
    ) ELSE true END),true) AS valid_stages,
    count(*) FILTER(WHERE e.action='request.transitioned') AS flow_count,
    coalesce(jsonb_agg(jsonb_build_object('revision',e.revision,'from',e.changed_fields->>'from_stage_id','to',e.changed_fields->>'to_stage_id','at',e.created_at) ORDER BY e.revision) FILTER(WHERE e.action='request.transitioned' AND e.revision<=q.revision),'[]'::jsonb) AS events
   FROM (SELECT * FROM private.crm_request_events x WHERE x.request_id=q.id ORDER BY x.revision LIMIT 10001) e
  ) h
  WHERE (SELECT count(*) FROM ids)<=1000
 ), reconstructed AS MATERIALIZED (
  SELECT h.*,CASE WHEN h.total-1=h.revision AND h.min_rev=0 AND h.max_rev=h.revision AND h.valid_creation AND h.valid_stages AND h.total<=10000
   THEN private.crm_flow_intervals(h.initial_stage::text,h.stage_id::text,h.created_at,h.events,cutoff) ELSE NULL END AS intervals
  FROM histories h
 ), visits AS MATERIALIZED (
  SELECT r.id,r.process_id,r.version_id,r.created_at,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'departed')::timestamptz AS departed,(a->>'seconds')::numeric AS seconds
  FROM reconstructed r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS (
  SELECT v.*,s.name AS stage_name,d.is_terminal AS terminal
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_stats AS (
  SELECT process_id,version_id,stage_id,stage_name,count(*) AS visits,round(avg(seconds),3) AS mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3) AS median_seconds
  FROM measured GROUP BY process_id,version_id,stage_id,stage_name
 ), completions AS (
  SELECT extract(epoch FROM departed-created_at) AS seconds FROM measured WHERE terminal
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',cutoff,
  'transitions',(SELECT count(*)::text FROM measured),'terminal_entries',(SELECT count(*)::text FROM completions),
  'lead_mean_seconds',(SELECT round(avg(seconds),3)::text FROM completions),
  'lead_median_seconds',(SELECT round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3)::text FROM completions),
  'excluded_incomplete_requests',(SELECT count(*)::text FROM reconstructed WHERE intervals IS NULL),
  'stage_visits',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'visits',s.visits::text,'mean_seconds',s.mean_seconds::text,'median_seconds',s.median_seconds::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_stats ORDER BY process_id,version_id,stage_id LIMIT 200) s JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_stats),(SELECT count(*) FROM ids),EXISTS(SELECT 1 FROM histories WHERE total>10000) INTO result,groups,candidates,oversized;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_flow(text,date,date,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_flow(text,date,date,uuid) TO service_role;

-- docs/e6/independent-analytics.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 155e39414e7917f13ec0273e03d99414d5c11e39
-- E6.2c: independent aggregate analytics permission, no default grants.
INSERT INTO public.app_permissions(key,label,group_name) VALUES('analytics.canonical_view','Просматривать универсальную агрегированную аналитику','Аналитика') ON CONFLICT(key) DO NOTHING;
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;
CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view']::text[]; $function$;
CREATE OR REPLACE FUNCTION public.local_crm_analytics_catalog(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 RETURN '{"version":2,"permission":"analytics.canonical_view","metrics":[{"key":"created","unit":"count","basis":"creation_cohort"},{"key":"open_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"terminal_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"created_by_day","unit":"count","basis":"creation_date_in_system_timezone"},{"key":"stage_distribution","unit":"count","basis":"current_versioned_stage_of_creation_cohort"}],"max_days":366,"max_stage_groups":200}'::jsonb;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_catalog(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_catalog(text) TO service_role;

CREATE OR REPLACE FUNCTION public.local_crm_analytics_overview(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; result jsonb; group_count bigint;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 WITH visible AS MATERIALIZED (
  SELECT q.process_id,q.version_id,q.stage_id,s.name AS stage_name,s.is_terminal,
   (q.created_at AT TIME ZONE zone)::date AS created_day
  FROM private.crm_requests q
  JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period)
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
 ), stage_counts AS (
  SELECT process_id,version_id,stage_id,stage_name,is_terminal,count(*) AS total
  FROM visible GROUP BY process_id,version_id,stage_id,stage_name,is_terminal
 ), daily AS (
  SELECT created_day,count(*) AS total FROM visible GROUP BY created_day
 ), days AS (
  SELECT p_from+i AS day FROM generate_series(0,p_until-p_from-1) i
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',statement_timestamp(),
  'created',(SELECT count(*)::text FROM visible),
  'open_now',(SELECT count(*)::text FROM visible WHERE NOT is_terminal),
  'terminal_now',(SELECT count(*)::text FROM visible WHERE is_terminal),
  'created_by_day',(SELECT jsonb_agg(jsonb_build_object('day',d.day,'count',coalesce(x.total,0)::text) ORDER BY d.day) FROM days d LEFT JOIN daily x ON x.created_day=d.day),
  'stage_distribution',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'terminal',s.is_terminal,'count',s.total::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_counts ORDER BY process_id,version_id,stage_id LIMIT 200) s
   JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_counts) INTO result,group_count;
 IF group_count>200 THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_overview(text,date,date,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_overview(text,date,date,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.local_crm_analytics_flow(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 -- First bound candidate requests. Never truncate returned statistics silently.
 WITH ids AS MATERIALIZED (
  SELECT DISTINCT e.request_id FROM private.crm_request_events e JOIN private.crm_requests q ON q.id=e.request_id
  WHERE e.action='request.transitioned' AND e.created_at>=lower(period) AND e.created_at<upper(period) AND e.created_at<=cutoff
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
  LIMIT 1001
 ), histories AS MATERIALIZED (
  SELECT q.id,q.process_id,q.version_id,q.created_at,q.stage_id,q.revision,i.id AS initial_stage,
    h.total,h.min_rev,h.max_rev,h.valid_creation,h.valid_stages,h.flow_count,h.events
  FROM ids JOIN private.crm_requests q ON q.id=ids.request_id
  JOIN private.crm_process_stages i ON i.version_id=q.version_id AND i.is_initial
  CROSS JOIN LATERAL (
   SELECT count(*) AS total,min(e.revision) AS min_rev,max(e.revision) AS max_rev,
    count(*) FILTER(WHERE e.revision=0 AND e.action='request.created')=1 AS valid_creation,
    coalesce(bool_and(CASE WHEN e.action='request.transitioned' THEN EXISTS(
     SELECT 1 FROM private.crm_process_transitions t WHERE t.version_id=q.version_id AND t.from_stage_id::text=e.changed_fields->>'from_stage_id' AND t.to_stage_id::text=e.changed_fields->>'to_stage_id'
    ) ELSE true END),true) AS valid_stages,
    count(*) FILTER(WHERE e.action='request.transitioned') AS flow_count,
    coalesce(jsonb_agg(jsonb_build_object('revision',e.revision,'from',e.changed_fields->>'from_stage_id','to',e.changed_fields->>'to_stage_id','at',e.created_at) ORDER BY e.revision) FILTER(WHERE e.action='request.transitioned' AND e.revision<=q.revision),'[]'::jsonb) AS events
   FROM (SELECT * FROM private.crm_request_events x WHERE x.request_id=q.id ORDER BY x.revision LIMIT 10001) e
  ) h
  WHERE (SELECT count(*) FROM ids)<=1000
 ), reconstructed AS MATERIALIZED (
  SELECT h.*,CASE WHEN h.total-1=h.revision AND h.min_rev=0 AND h.max_rev=h.revision AND h.valid_creation AND h.valid_stages AND h.total<=10000
   THEN private.crm_flow_intervals(h.initial_stage::text,h.stage_id::text,h.created_at,h.events,cutoff) ELSE NULL END AS intervals
  FROM histories h
 ), visits AS MATERIALIZED (
  SELECT r.id,r.process_id,r.version_id,r.created_at,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'departed')::timestamptz AS departed,(a->>'seconds')::numeric AS seconds
  FROM reconstructed r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS (
  SELECT v.*,s.name AS stage_name,d.is_terminal AS terminal
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_stats AS (
  SELECT process_id,version_id,stage_id,stage_name,count(*) AS visits,round(avg(seconds),3) AS mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3) AS median_seconds
  FROM measured GROUP BY process_id,version_id,stage_id,stage_name
 ), completions AS (
  SELECT extract(epoch FROM departed-created_at) AS seconds FROM measured WHERE terminal
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',cutoff,
  'transitions',(SELECT count(*)::text FROM measured),'terminal_entries',(SELECT count(*)::text FROM completions),
  'lead_mean_seconds',(SELECT round(avg(seconds),3)::text FROM completions),
  'lead_median_seconds',(SELECT round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3)::text FROM completions),
  'excluded_incomplete_requests',(SELECT count(*)::text FROM reconstructed WHERE intervals IS NULL),
  'stage_visits',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'visits',s.visits::text,'mean_seconds',s.mean_seconds::text,'median_seconds',s.median_seconds::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_stats ORDER BY process_id,version_id,stage_id LIMIT 200) s JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_stats),(SELECT count(*) FROM ids),EXISTS(SELECT 1 FROM histories WHERE total>10000) INTO result,groups,candidates,oversized;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_flow(text,date,date,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_flow(text,date,date,uuid) TO service_role;

-- docs/e6/analytics-policy.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 19449024f98e89b884a1e05ae81bf9d21db89285
-- E6.3a: immutable version-pinned policy for historical time and SLA.
-- Empty object: calendar time, no classified outcomes, no cycle/SLA targets.
ALTER TABLE private.crm_process_versions ADD COLUMN analytics_policy jsonb NOT NULL DEFAULT '{}' CHECK(jsonb_typeof(analytics_policy)='object');

CREATE FUNCTION private.crm_validate_work_intervals(p_intervals jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE x jsonb; a int; b int; last_end int:=0;
BEGIN
 IF jsonb_typeof(p_intervals) IS DISTINCT FROM 'array' OR jsonb_array_length(p_intervals)>8 THEN RAISE EXCEPTION 'Invalid work intervals' USING errcode='22023';END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(p_intervals) LOOP
  IF jsonb_typeof(x) IS DISTINCT FROM 'array' OR jsonb_array_length(x)<>2 THEN RAISE EXCEPTION 'Invalid interval pair' USING errcode='22023';END IF;
  IF jsonb_typeof(x->0) IS DISTINCT FROM 'number' OR jsonb_typeof(x->1) IS DISTINCT FROM 'number' OR (x->>0)!~'^[0-9]{1,4}$' OR (x->>1)!~'^[0-9]{1,4}$' THEN RAISE EXCEPTION 'Invalid interval minute' USING errcode='22023';END IF;
  a:=(x->>0)::int;b:=(x->>1)::int;
  IF a<last_end OR b<=a OR b>1440 THEN RAISE EXCEPTION 'Overlapping or invalid work interval' USING errcode='22023';END IF;
  last_end:=b;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_work_intervals(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_analytics_policy(p_version uuid,p_policy jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE k text; v jsonb; cal jsonb; d date;
BEGIN
 IF jsonb_typeof(p_policy) IS DISTINCT FROM 'object' OR pg_column_size(p_policy)>65536 OR (p_policy-ARRAY['time_mode','calendar','cycle_start_stage_id','outcomes','process_sla_minutes','stage_sla_minutes'])<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid analytics policy' USING errcode='22023';END IF;
 IF p_policy?'time_mode' AND (jsonb_typeof(p_policy->'time_mode') IS DISTINCT FROM 'string' OR p_policy->>'time_mode' NOT IN ('calendar','working')) THEN RAISE EXCEPTION 'Invalid time mode' USING errcode='22023';END IF;
 cal:=p_policy->'calendar';
 IF coalesce(p_policy->>'time_mode','calendar')='working' AND cal IS NULL THEN RAISE EXCEPTION 'Working calendar required' USING errcode='22023';END IF;
 IF cal IS NOT NULL THEN
  IF jsonb_typeof(cal) IS DISTINCT FROM 'object' OR NOT(cal ?& ARRAY['timezone','week','exceptions']) OR (cal-ARRAY['timezone','week','exceptions'])<>'{}'::jsonb OR jsonb_typeof(cal->'timezone') IS DISTINCT FROM 'string' OR length(cal->>'timezone')>100 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=cal->>'timezone') OR cal->>'timezone' LIKE 'posix/%' OR cal->>'timezone' LIKE 'right/%' THEN RAISE EXCEPTION 'Invalid calendar' USING errcode='22023';END IF;
  IF jsonb_typeof(cal->'week') IS DISTINCT FROM 'object' OR jsonb_typeof(cal->'exceptions') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid calendar days' USING errcode='22023';END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(cal->'exceptions'))>366 THEN RAISE EXCEPTION 'Too many calendar exceptions' USING errcode='22023';END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(cal->'week') LOOP
   IF k NOT IN ('1','2','3','4','5','6','7') THEN RAISE EXCEPTION 'Invalid weekday' USING errcode='22023';END IF;
   PERFORM private.crm_validate_work_intervals(v);
  END LOOP;
  FOR k,v IN SELECT key,value FROM jsonb_each(cal->'exceptions') LOOP
   IF k!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'Invalid exception date' USING errcode='22023';END IF;
   BEGIN d:=k::date; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RAISE EXCEPTION 'Invalid exception date' USING errcode='22023';END;
   IF to_char(d,'YYYY-MM-DD')<>k OR d<date '2000-01-01' OR d>date '2100-12-31' THEN RAISE EXCEPTION 'Invalid exception date' USING errcode='22023';END IF;
   PERFORM private.crm_validate_work_intervals(v);
  END LOOP;
 END IF;
 IF p_policy?'cycle_start_stage_id' AND p_policy->'cycle_start_stage_id'<>'null'::jsonb AND (jsonb_typeof(p_policy->'cycle_start_stage_id') IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=p_policy->>'cycle_start_stage_id' AND NOT s.is_terminal)) THEN RAISE EXCEPTION 'Invalid cycle start stage' USING errcode='22023';END IF;
 IF p_policy?'process_sla_minutes' AND p_policy->'process_sla_minutes'<>'null'::jsonb THEN
  v:=p_policy->'process_sla_minutes';
  IF jsonb_typeof(v) IS DISTINCT FROM 'number' OR v::text!~'^[1-9][0-9]{0,6}$' THEN RAISE EXCEPTION 'Invalid process SLA' USING errcode='22023';END IF;
  IF v::text::int>5256000 THEN RAISE EXCEPTION 'Process SLA limit' USING errcode='22023';END IF;
 END IF;
 IF p_policy?'outcomes' THEN
  IF jsonb_typeof(p_policy->'outcomes') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid outcomes' USING errcode='22023';END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(p_policy->'outcomes') LOOP
   IF jsonb_typeof(v) IS DISTINCT FROM 'string' OR v#>>'{}' NOT IN ('success','failure','cancelled','other') OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=k AND s.is_terminal) THEN RAISE EXCEPTION 'Invalid terminal outcome' USING errcode='22023';END IF;
  END LOOP;
 END IF;
 IF p_policy?'stage_sla_minutes' THEN
  IF jsonb_typeof(p_policy->'stage_sla_minutes') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid stage SLA' USING errcode='22023';END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(p_policy->'stage_sla_minutes') LOOP
   IF jsonb_typeof(v) IS DISTINCT FROM 'number' OR v::text!~'^[1-9][0-9]{0,6}$' OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=k AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Invalid stage SLA' USING errcode='22023';END IF;
   IF v::text::int>5256000 THEN RAISE EXCEPTION 'Stage SLA limit' USING errcode='22023';END IF;
  END LOOP;
 END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_analytics_policy(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Input policy is already validated and stored on the immutable version.
-- Work intervals are local wall-clock boundaries, elapsed overlap in seconds.
-- Date exceptions replace the corresponding weekday; missing day = closed.
CREATE FUNCTION private.crm_policy_seconds(p_policy jsonb,p_start timestamptz,p_end timestamptz)
RETURNS numeric LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE zone text; cal jsonb; first_day date; last_day date; seconds numeric;
BEGIN
 IF p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end) OR p_end<p_start THEN RETURN NULL;END IF;
 IF coalesce(p_policy->>'time_mode','calendar')='calendar' THEN RETURN extract(epoch FROM p_end-p_start);END IF;
 cal:=p_policy->'calendar';zone:=cal->>'timezone';
 first_day:=(p_start AT TIME ZONE zone)::date;last_day:=(p_end AT TIME ZONE zone)::date;
 IF last_day-first_day>3660 THEN RETURN NULL;END IF;
 WITH days AS (SELECT first_day+i AS day FROM generate_series(0,last_day-first_day) i),
 windows AS (
  SELECT greatest(p_start,(d.day::timestamp+make_interval(mins=>(x->>0)::int)) AT TIME ZONE zone) AS a,
   least(p_end,(d.day::timestamp+make_interval(mins=>(x->>1)::int)) AT TIME ZONE zone) AS b
  FROM days d CROSS JOIN LATERAL jsonb_array_elements(coalesce(cal->'exceptions'->to_char(d.day,'YYYY-MM-DD'),cal->'week'->extract(isodow FROM d.day)::int::text,'[]'::jsonb)) x
 ), merged AS (
  SELECT range_agg(tstzrange(a,b,'[)')) AS r FROM windows WHERE b>a
 )
 SELECT coalesce(sum(extract(epoch FROM upper(u.segment)-lower(u.segment))),0) INTO seconds FROM merged CROSS JOIN LATERAL unnest(merged.r) AS u(segment);
 RETURN seconds;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_policy_seconds(jsonb,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),'form_layout',v.form_layout,'analytics_policy',v.analytics_policy,
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'field_conditions',e.field_conditions,'field_condition_groups',e.field_condition_groups,'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;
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
 OR (p_graph-ARRAY['stages','transitions','fields','form_layout','analytics_policy'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys','field_conditions','field_condition_groups'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
  IF v_e ? 'field_condition_groups' AND jsonb_typeof(v_e->'field_condition_groups') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid condition groups' USING errcode='22023'; END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys,field_conditions,field_condition_groups)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)),
   coalesce(v_e->'field_conditions',(SELECT old_edge->'field_conditions' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb),
   coalesce(v_e->'field_condition_groups',(SELECT old_edge->'field_condition_groups' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 PERFORM private.crm_validate_field_condition_groups(v_version,t.field_conditions,t.field_condition_groups) FROM private.crm_process_transitions t WHERE t.version_id=v_version;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 IF p_graph ? 'form_layout' THEN
  PERFORM private.crm_validate_form_layout(v_version,p_graph->'form_layout');
  UPDATE private.crm_process_versions SET form_layout=p_graph->'form_layout' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_form_layout(v_version,(SELECT form_layout FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 IF p_graph ? 'analytics_policy' THEN
  PERFORM private.crm_validate_analytics_policy(v_version,p_graph->'analytics_policy');
  UPDATE private.crm_process_versions SET analytics_policy=p_graph->'analytics_policy' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_analytics_policy(v_version,(SELECT analytics_policy FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;

-- Revalidate on publication in addition to draft save. The existing immutable
-- published-definition trigger protects the new column along with the graph.
CREATE OR REPLACE FUNCTION private.crm_guard_graph_publication()
RETURNS trigger LANGUAGE plpgsql SET search_path=''
AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.published_at IS NOT NULL THEN RAISE EXCEPTION 'Create draft before publication' USING errcode='55000';END IF;
 ELSIF OLD.published_at IS NULL AND NEW.published_at IS NOT NULL THEN
  IF NOT private.crm_validate_process_graph(NEW.id) THEN RAISE EXCEPTION 'Invalid process graph' USING errcode='22023';END IF;
  PERFORM private.crm_validate_analytics_policy(NEW.id,NEW.analytics_policy);
 END IF;
 RETURN NEW;
END;
$f$;

-- docs/e6/analytics-policy-flow.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 86a6d72ffce4bdca0b1b040c3112089206d5cd49
-- E6.3b: apply immutable version analytics policies to historical flow.
-- Independent permission remains the sole row-level reporting authority.
CREATE OR REPLACE FUNCTION public.local_crm_analytics_catalog(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 RETURN '{"version":3,"permission":"analytics.canonical_view","metrics":[{"key":"created","unit":"count","basis":"creation_cohort"},{"key":"open_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"terminal_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"created_by_day","unit":"count","basis":"creation_date_in_system_timezone"},{"key":"stage_distribution","unit":"count","basis":"current_versioned_stage_of_creation_cohort"},{"key":"transitions","unit":"count","basis":"transition_period"},{"key":"terminal_entries","unit":"count","basis":"transition_period"},{"key":"outcomes","unit":"count","basis":"terminal_entry_version_classification"},{"key":"duration_by_mode","unit":"seconds","basis":"terminal_entry_lead_cycle_version_time_policy"},{"key":"stage_visits","unit":"seconds","basis":"closed_visits_version_time_policy"},{"key":"process_sla","unit":"count","basis":"terminal_entry_lead_target"},{"key":"stage_sla","unit":"count","basis":"closed_visit_target"}],"max_days":366,"max_stage_groups":200,"max_flow_requests":1000,"max_flow_events":20000,"max_working_day_budget":100000}'::jsonb;
END;
$f$;

-- Count at most 20,001 rows before assembling any history JSON.
CREATE FUNCTION private.crm_flow_event_budget_exceeded(p_ids uuid[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT count(*)>20000 FROM (
  SELECT 1 FROM unnest(p_ids) AS i(id)
  JOIN private.crm_request_events e ON e.request_id=i.id
  LIMIT 20001
 ) bounded
$f$;
REVOKE ALL ON FUNCTION private.crm_flow_event_budget_exceeded(uuid[]) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_analytics_flow(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 -- First bound candidate requests. Never truncate returned statistics silently.
 WITH ids AS MATERIALIZED (
  SELECT q.id AS request_id FROM private.crm_requests q
  WHERE (p_process IS NULL OR q.process_id=p_process)
   AND EXISTS(SELECT 1 FROM private.crm_request_events e WHERE e.request_id=q.id AND e.action='request.transitioned'
     AND e.created_at>=lower(period) AND e.created_at<upper(period) AND e.created_at<=cutoff)
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
  LIMIT 1001
 ), eligible AS MATERIALIZED (
  SELECT q.id,q.process_id,q.version_id,q.created_at,q.stage_id,q.revision,i.id AS initial_stage,v.analytics_policy AS policy
  FROM ids JOIN private.crm_requests q ON q.id=ids.request_id
  JOIN private.crm_process_versions v ON v.id=q.version_id AND v.process_id=q.process_id
  JOIN private.crm_process_stages i ON i.version_id=q.version_id AND i.is_initial
 ), work_budget AS MATERIALIZED (
  SELECT CASE WHEN (SELECT count(*) FROM ids)>1000 THEN true
   WHEN coalesce(sum(CASE WHEN policy->>'time_mode'='working' THEN greatest(0,ceil(extract(epoch FROM cutoff-created_at)/86400))+2 ELSE 0 END),0)>100000 THEN true
   ELSE private.crm_flow_event_budget_exceeded(coalesce(array_agg(id),ARRAY[]::uuid[])) END AS exceeded
  FROM eligible
 ), histories AS MATERIALIZED (
  SELECT q.*,h.total,h.min_rev,h.max_rev,h.valid_creation,h.valid_stages,h.flow_count,h.events
  FROM (SELECT * FROM eligible WHERE NOT (SELECT exceeded FROM work_budget)) q
  CROSS JOIN LATERAL (
   SELECT count(*) AS total,min(e.revision) AS min_rev,max(e.revision) AS max_rev,
    count(*) FILTER(WHERE e.revision=0 AND e.action='request.created')=1 AS valid_creation,
    coalesce(bool_and(CASE WHEN e.action='request.transitioned' THEN EXISTS(
     SELECT 1 FROM private.crm_process_transitions t WHERE t.version_id=q.version_id AND t.from_stage_id::text=e.changed_fields->>'from_stage_id' AND t.to_stage_id::text=e.changed_fields->>'to_stage_id'
    ) ELSE true END),true) AS valid_stages,
    count(*) FILTER(WHERE e.action='request.transitioned') AS flow_count,
    coalesce(jsonb_agg(jsonb_build_object('revision',e.revision,'from',e.changed_fields->>'from_stage_id','to',e.changed_fields->>'to_stage_id','at',e.created_at) ORDER BY e.revision) FILTER(WHERE e.action='request.transitioned' AND e.revision<=q.revision),'[]'::jsonb) AS events
   FROM (SELECT * FROM private.crm_request_events x WHERE x.request_id=q.id ORDER BY x.revision LIMIT 10001) e
  ) h
 ), reconstructed AS MATERIALIZED (
  SELECT h.*,CASE WHEN h.total-1=h.revision AND h.min_rev=0 AND h.max_rev=h.revision AND h.valid_creation AND h.valid_stages AND h.total<=10000
   THEN private.crm_flow_intervals(h.initial_stage::text,h.stage_id::text,h.created_at,h.events,cutoff) ELSE NULL END AS intervals
  FROM histories h WHERE NOT (SELECT exceeded FROM work_budget)
 ), cycle_starts AS MATERIALIZED (
  SELECT r.*, (SELECT min((a->>'entered')::timestamptz) FROM jsonb_array_elements(r.intervals) a WHERE a->>'stage_id'=r.policy->>'cycle_start_stage_id') AS cycle_started
  FROM reconstructed r
 ), visits AS MATERIALIZED (
  SELECT r.id,r.process_id,r.version_id,r.created_at,r.policy,r.cycle_started,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'entered')::timestamptz AS entered,(a->>'departed')::timestamptz AS departed
  FROM cycle_starts r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS MATERIALIZED (
  SELECT v.*,s.name AS stage_name,d.is_terminal AS terminal,
    coalesce(v.policy->>'time_mode','calendar') AS time_mode,
    private.crm_policy_seconds(v.policy,v.entered,v.departed) AS seconds,
    (v.policy->'stage_sla_minutes'->>v.stage_id)::numeric*60 AS target_seconds
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_stats AS (
  SELECT process_id,version_id,stage_id,stage_name,time_mode,count(*) AS visits,count(seconds) AS measured_visits,
   round(sum(seconds),3) AS total_seconds,round(avg(seconds),3) AS mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3) AS median_seconds,
   count(*) FILTER(WHERE seconds IS NOT NULL AND target_seconds IS NOT NULL) AS sla_measured,
   count(*) FILTER(WHERE seconds>target_seconds) AS sla_breached
  FROM measured GROUP BY process_id,version_id,stage_id,stage_name,time_mode
 ), completions AS MATERIALIZED (
  SELECT time_mode,coalesce(policy->'outcomes'->>to_stage_id,'unclassified') AS outcome,
   private.crm_policy_seconds(policy,created_at,departed) AS lead_seconds,
   private.crm_policy_seconds(policy,cycle_started,departed) AS cycle_seconds,
   (policy->>'process_sla_minutes')::numeric*60 AS target_seconds
  FROM measured WHERE terminal
 ), duration_stats AS (
  SELECT time_mode,count(*) AS terminals,count(lead_seconds) AS lead_measured,count(cycle_seconds) AS cycle_measured,
   round(avg(lead_seconds),3) AS lead_mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY lead_seconds::double precision)::numeric,3) AS lead_median_seconds,
   round(avg(cycle_seconds),3) AS cycle_mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY cycle_seconds::double precision)::numeric,3) AS cycle_median_seconds,
   count(*) FILTER(WHERE lead_seconds IS NOT NULL AND target_seconds IS NOT NULL) AS process_sla_measured,
   count(*) FILTER(WHERE lead_seconds>target_seconds) AS process_sla_breached
  FROM completions GROUP BY time_mode
 ), outcome_keys AS (
  SELECT unnest(ARRAY['success','failure','cancelled','other','unclassified']) AS outcome
 ), outcome_counts AS (
  SELECT outcome,count(*) AS total FROM completions GROUP BY outcome
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',cutoff,
  'transitions',(SELECT count(*)::text FROM measured),'terminal_entries',(SELECT count(*)::text FROM completions),
  'outcomes',(SELECT jsonb_object_agg(k.outcome,coalesce(c.total,0)::text) FROM outcome_keys k LEFT JOIN outcome_counts c USING(outcome)),
  'duration_by_mode',(SELECT coalesce(jsonb_agg(jsonb_build_object('time_mode',d.time_mode,'terminals',d.terminals::text,'lead_measured',d.lead_measured::text,'cycle_measured',d.cycle_measured::text,'lead_mean_seconds',d.lead_mean_seconds::text,'lead_median_seconds',d.lead_median_seconds::text,'cycle_mean_seconds',d.cycle_mean_seconds::text,'cycle_median_seconds',d.cycle_median_seconds::text,'process_sla_measured',d.process_sla_measured::text,'process_sla_breached',d.process_sla_breached::text) ORDER BY d.time_mode),'[]'::jsonb) FROM duration_stats d),
  'excluded_incomplete_requests',(SELECT count(*)::text FROM reconstructed WHERE intervals IS NULL),
  'stage_visits',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'time_mode',s.time_mode,'visits',s.visits::text,'measured_visits',s.measured_visits::text,'total_seconds',s.total_seconds::text,'mean_seconds',s.mean_seconds::text,'median_seconds',s.median_seconds::text,'sla_measured',s.sla_measured::text,'sla_breached',s.sla_breached::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_stats ORDER BY process_id,version_id,stage_id LIMIT 200) s JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_stats),(SELECT count(*) FROM ids),
 (EXISTS(SELECT 1 FROM histories WHERE total>10000) OR (SELECT exceeded FROM work_budget)) INTO result,groups,candidates,oversized;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;

-- docs/e6/report-builder.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / 28edf87fbdb3cbd2ffe5d6b55310b9e0a965c1e0
-- E6.4a: personal report definitions, never persisted report data or access grants.
CREATE TABLE private.crm_analytics_reports (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 120 AND name=btrim(name) AND name !~ '[[:cntrl:]]'),
 config jsonb NOT NULL CHECK(jsonb_typeof(config)='object'),
 archived boolean NOT NULL DEFAULT false,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX crm_analytics_reports_active_name ON private.crm_analytics_reports(owner_id,lower(name)) WHERE NOT archived;
CREATE INDEX crm_analytics_reports_owner_idx ON private.crm_analytics_reports(owner_id,id);
ALTER TABLE private.crm_analytics_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_analytics_reports FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_report_actor(p_token text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE actor uuid;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') OR NOT private.e1_has_explicit_permission(p_token,'analytics.canonical_view') THEN
  RAISE EXCEPTION 'Analytics access denied' USING errcode='42501';END IF;
 RETURN actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_actor(text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_report_lock_actor(p_token text)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE actor uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501';END IF;
 actor:=private.crm_report_actor(p_token);
 PERFORM pg_advisory_xact_lock(hashtextextended('crm.analytics.report:'||actor::text,0));
 -- Revalidate after waiting; never use a caller-supplied owner ID.
 IF private.crm_report_actor(p_token) IS DISTINCT FROM actor THEN RAISE EXCEPTION 'Session changed' USING errcode='42501';END IF;
 RETURN actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_lock_actor(text) FROM PUBLIC,anon,authenticated,service_role;

-- Relative windows use the configured reporting timezone and a single server instant.
-- Fixed dates remain in the definition as a backward-compatible editing fallback.
CREATE FUNCTION private.crm_report_relative_bounds(p_period text,p_now timestamptz,p_zone text)
RETURNS date[] LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE today date; month_start date;
BEGIN
 IF p_now IS NULL OR p_zone IS NULL THEN RAISE EXCEPTION 'Invalid report clock' USING errcode='22023';END IF;
 today:=(p_now AT TIME ZONE p_zone)::date;
 month_start:=date_trunc('month',today::timestamp)::date;
 CASE p_period
 WHEN 'current_month' THEN RETURN ARRAY[month_start,(month_start+interval '1 month')::date];
 WHEN 'previous_month' THEN RETURN ARRAY[(month_start-interval '1 month')::date,month_start];
 WHEN 'last_7_days' THEN RETURN ARRAY[today-6,today+1];
 WHEN 'last_30_days' THEN RETURN ARRAY[today-29,today+1];
 ELSE RAISE EXCEPTION 'Invalid relative period' USING errcode='22023';
 END CASE;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_relative_bounds(text,timestamptz,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_report_config(p_config jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE allowed text[]; a date; b date; zone text; m jsonb;
BEGIN
 IF jsonb_typeof(p_config) IS DISTINCT FROM 'object' OR pg_column_size(p_config)>8192
 OR NOT(p_config ?& ARRAY['version','mode','from','until','process_id','metrics'])
 OR (p_config-ARRAY['version','mode','from','until','process_id','metrics','period'])<>'{}'::jsonb
 OR p_config->'version' IS DISTINCT FROM '1'::jsonb OR jsonb_typeof(p_config->'mode') IS DISTINCT FROM 'string'
 OR p_config->>'mode' NOT IN ('cohort','flow') THEN RAISE EXCEPTION 'Invalid report config' USING errcode='22023';END IF;
 IF p_config?'period' AND (jsonb_typeof(p_config->'period') IS DISTINCT FROM 'string' OR p_config->>'period' NOT IN ('fixed','current_month','previous_month','last_7_days','last_30_days')) THEN RAISE EXCEPTION 'Invalid report period mode' USING errcode='22023';END IF;
 IF jsonb_typeof(p_config->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(p_config->'until') IS DISTINCT FROM 'string'
 OR p_config->>'from' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR p_config->>'until' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 THEN RAISE EXCEPTION 'Invalid report dates' USING errcode='22023';END IF;
 BEGIN a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;
 EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RAISE EXCEPTION 'Invalid report dates' USING errcode='22023';END;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 PERFORM private.crm_analytics_period(a,b,zone);
 IF p_config->'process_id'<>'null'::jsonb AND (jsonb_typeof(p_config->'process_id') IS DISTINCT FROM 'string' OR p_config->>'process_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RAISE EXCEPTION 'Invalid process filter' USING errcode='22023';END IF;
 allowed:=CASE p_config->>'mode' WHEN 'cohort' THEN ARRAY['created','open_now','terminal_now','created_by_day','stage_distribution','by_process','by_department','by_team'] ELSE ARRAY['transitions','terminal_entries','outcomes','duration_by_mode','stage_visits','process_sla','stage_sla'] END;
 IF jsonb_typeof(p_config->'metrics') IS DISTINCT FROM 'array' OR jsonb_array_length(p_config->'metrics') NOT BETWEEN 1 AND cardinality(allowed) THEN RAISE EXCEPTION 'Invalid report metrics' USING errcode='22023';END IF;
 FOR m IN SELECT value FROM jsonb_array_elements(p_config->'metrics') LOOP
  IF jsonb_typeof(m) IS DISTINCT FROM 'string' OR NOT(m#>>'{}'=ANY(allowed)) THEN RAISE EXCEPTION 'Unsupported report metric' USING errcode='22023';END IF;
 END LOOP;
 IF (SELECT count(DISTINCT value) FROM jsonb_array_elements(p_config->'metrics'))<>jsonb_array_length(p_config->'metrics') THEN RAISE EXCEPTION 'Duplicate metric' USING errcode='22023';END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_report_config(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_report_snapshot(r private.crm_analytics_reports)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT jsonb_build_object('id',r.id,'name',r.name,'config',r.config,'archived',r.archived,'revision',r.revision::text,'updated_at',r.updated_at) $f$;
REVOKE ALL ON FUNCTION private.crm_report_snapshot(private.crm_analytics_reports) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_reports_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token);
BEGIN
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(private.crm_report_snapshot(r) ORDER BY r.archived,lower(r.name),r.id) FROM private.crm_analytics_reports r WHERE r.owner_id=actor),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_reports_list(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_reports_list(text) TO service_role;

CREATE FUNCTION public.local_crm_report_save(p_token text,p_report uuid,p_revision bigint,p_name text,p_config jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_reports%ROWTYPE; nm text:=btrim(p_name);
BEGIN
 IF nm IS NULL OR length(nm) NOT BETWEEN 1 AND 120 OR nm ~ '[[:cntrl:]]' OR (p_report IS NULL)<>(p_revision IS NULL) OR p_revision<0 THEN RAISE EXCEPTION 'Invalid report identity or name' USING errcode='22023';END IF;
 PERFORM private.crm_validate_report_config(p_config);
 IF p_report IS NULL THEN
  IF (SELECT count(*) FROM private.crm_analytics_reports WHERE owner_id=actor)>=100 OR (SELECT count(*) FROM private.crm_analytics_reports WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Personal report limit' USING errcode='22023';END IF;
  INSERT INTO private.crm_analytics_reports(owner_id,name,config) VALUES(actor,nm,p_config) RETURNING * INTO r;
 ELSE
  SELECT * INTO r FROM private.crm_analytics_reports WHERE id=p_report AND owner_id=actor AND NOT archived FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Report unavailable' USING errcode='42501';END IF;
  IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Report changed' USING errcode='40001';END IF;
  IF (r.name,r.config) IS DISTINCT FROM (nm,p_config) THEN
   UPDATE private.crm_analytics_reports SET name=nm,config=p_config,revision=revision+1,updated_at=clock_timestamp() WHERE id=r.id RETURNING * INTO r;
  END IF;
 END IF;
 RETURN private.crm_report_snapshot(r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_save(text,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_save(text,uuid,bigint,text,jsonb) TO service_role;

CREATE FUNCTION public.local_crm_report_archive_set(p_token text,p_report uuid,p_revision bigint,p_archived boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_reports%ROWTYPE;
BEGIN
 IF p_archived IS NULL OR p_revision IS NULL OR p_revision<0 THEN RAISE EXCEPTION 'Invalid archive request' USING errcode='22023';END IF;
 SELECT * INTO r FROM private.crm_analytics_reports WHERE id=p_report AND owner_id=actor FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Report unavailable' USING errcode='42501';END IF;
 IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Report changed' USING errcode='40001';END IF;
 IF r.archived IS DISTINCT FROM p_archived THEN
  IF NOT p_archived AND (SELECT count(*) FROM private.crm_analytics_reports WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Personal report limit' USING errcode='22023';END IF;
  UPDATE private.crm_analytics_reports SET archived=p_archived,revision=revision+1,updated_at=clock_timestamp() WHERE id=r.id RETURNING * INTO r;
 END IF;
 RETURN private.crm_report_snapshot(r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_archive_set(text,uuid,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_archive_set(text,uuid,bigint,boolean) TO service_role;

-- Filter choices expose names only for processes with currently authorized rows.
-- Keyset pagination, no unrestricted process directory or saved name snapshot.
CREATE FUNCTION public.local_crm_report_processes(p_token text,p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb;
BEGIN
 WITH page AS MATERIALIZED (
  SELECT p.id,p.name FROM private.e1_processes p
  WHERE (p_after IS NULL OR p.id>p_after) AND EXISTS(
   SELECT 1 FROM private.crm_requests q WHERE q.process_id=p.id AND private.crm_has_request_permission_for_user(actor,'analytics.canonical_view',q.id))
  ORDER BY p.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END) INTO result FROM items;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_processes(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_processes(text,uuid) TO service_role;

-- Fixed metric projection. Reuse scoped, bounded analytical RPCs; no dynamic SQL.
CREATE FUNCTION private.crm_report_project(p_config jsonb,p_result jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE k text; v jsonb; out_metrics jsonb:='{}';
BEGIN
 FOR k IN SELECT value FROM jsonb_array_elements_text(p_config->'metrics') LOOP
  IF k IN ('duration_by_mode','process_sla') AND jsonb_typeof(p_result->'duration_by_mode') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  IF k IN ('stage_visits','stage_sla') AND jsonb_typeof(p_result->'stage_visits') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  CASE k
  WHEN 'duration_by_mode' THEN
   SELECT coalesce(jsonb_agg(x-ARRAY['process_sla_measured','process_sla_breached'] ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'duration_by_mode') WITH ORDINALITY t(x,ord);
  WHEN 'stage_visits' THEN
   SELECT coalesce(jsonb_agg(x-ARRAY['sla_measured','sla_breached'] ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'stage_visits') WITH ORDINALITY t(x,ord);
  WHEN 'process_sla' THEN
   SELECT coalesce(jsonb_agg(jsonb_build_object('time_mode',x->'time_mode','measured',x->'process_sla_measured','breached',x->'process_sla_breached') ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'duration_by_mode') WITH ORDINALITY t(x,ord);
  WHEN 'stage_sla' THEN
   SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',x->'process_id','process_name',x->'process_name','version_id',x->'version_id','version_no',x->'version_no','stage_id',x->'stage_id','stage_name',x->'stage_name','time_mode',x->'time_mode','measured',x->'sla_measured','breached',x->'sla_breached') ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'stage_visits') WITH ORDINALITY t(x,ord);
  ELSE v:=p_result->k;
  END CASE;
  IF v IS NULL THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  out_metrics:=out_metrics||jsonb_build_object(k,v);
 END LOOP;
 RETURN jsonb_build_object('from',p_result->'from','until',p_result->'until','timezone',p_result->'timezone','as_of',p_result->'as_of','excluded_incomplete_requests',coalesce(p_result->'excluded_incomplete_requests','"0"'::jsonb),'metrics',out_metrics);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_project(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Optional creation-cohort breakdowns. Names only from groups with visible requests.
CREATE FUNCTION private.crm_report_cohort_breakdowns(p_actor uuid,p_from date,p_until date,p_process uuid,p_metrics jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; result jsonb; oversized boolean;
BEGIN
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 WITH visible AS MATERIALIZED (
  SELECT q.process_id,q.department_id,q.team_id,s.is_terminal
  FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period)
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission_for_user(p_actor,'analytics.canonical_view',q.id)
 ), grouped AS MATERIALIZED (
  SELECT d.metric,d.group_id,count(*) AS created,count(*) FILTER(WHERE NOT v.is_terminal) AS open_now,count(*) FILTER(WHERE v.is_terminal) AS terminal_now
  FROM visible v CROSS JOIN LATERAL (VALUES ('by_process',v.process_id),('by_department',v.department_id),('by_team',v.team_id)) d(metric,group_id)
  WHERE p_metrics?d.metric GROUP BY d.metric,d.group_id
 ), limits AS (
  SELECT coalesce(bool_or(n>200),false) AS exceeded FROM (SELECT count(*) n FROM grouped GROUP BY metric) x
 ), named AS (
  SELECT g.*,CASE g.metric WHEN 'by_process' THEN p.name WHEN 'by_department' THEN dep.name WHEN 'by_team' THEN t.name END AS group_name,
   CASE WHEN g.metric='by_team' THEN td.name ELSE NULL END AS department_name
  FROM grouped g
  LEFT JOIN private.e1_processes p ON g.metric='by_process' AND p.id=g.group_id
  LEFT JOIN private.e1_departments dep ON g.metric='by_department' AND dep.id=g.group_id
  LEFT JOIN private.e1_teams t ON g.metric='by_team' AND t.id=g.group_id
  LEFT JOIN private.e1_departments td ON td.id=t.department_id
  WHERE NOT (SELECT exceeded FROM limits)
 ), buckets AS (
  SELECT metric,jsonb_agg(jsonb_build_object('group_id',group_id,'group_name',group_name,'department_name',department_name,
    'created',created::text,'open_now',open_now::text,'terminal_now',terminal_now::text) ORDER BY group_name NULLS LAST,group_id NULLS LAST) AS rows
  FROM named GROUP BY metric
 )
 SELECT coalesce(jsonb_object_agg(k,coalesce(b.rows,'[]'::jsonb)),'{}'::jsonb),(SELECT exceeded FROM limits)
 INTO result,oversized
 FROM unnest(ARRAY['by_process','by_department','by_team']) AS keys(k) LEFT JOIN buckets b ON b.metric=k WHERE p_metrics?k;
 IF oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_cohort_breakdowns(uuid,date,date,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_report_run(p_token text,p_config jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb; a date; b date; pr uuid; bounds date[]; zone text;
BEGIN
 PERFORM private.crm_validate_report_config(p_config);
 a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;pr:=(p_config->>'process_id')::uuid;
 IF coalesce(p_config->>'period','fixed')<>'fixed' THEN
  SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
  bounds:=private.crm_report_relative_bounds(p_config->>'period',statement_timestamp(),zone);
  a:=bounds[1];b:=bounds[2];
  PERFORM private.crm_analytics_period(a,b,zone);
 END IF;
 IF p_config->>'mode'='cohort' THEN
  IF (p_config->'metrics')?|ARRAY['created','open_now','terminal_now','created_by_day','stage_distribution'] THEN
   result:=public.local_crm_analytics_overview(p_token,a,b,pr);
  ELSE
   SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
   result:=jsonb_build_object('from',a,'until',b,'timezone',zone,'as_of',statement_timestamp());
  END IF;
  IF (p_config->'metrics')?|ARRAY['by_process','by_department','by_team'] THEN
   result:=result||private.crm_report_cohort_breakdowns(actor,a,b,pr,p_config->'metrics');
  END IF;
 ELSE result:=public.local_crm_analytics_flow(p_token,a,b,pr);END IF;
 RETURN private.crm_report_project(p_config,result);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_run(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_run(text,jsonb) TO service_role;

-- Same reconstruction, cutoff, candidate and budget rules as policy-flow aggregation.
-- Keep these CTEs in sync with analytics-policy-flow.candidate.sql; no new event store.
CREATE FUNCTION private.crm_report_flow_drilldown(p_token text,p_actor uuid,period tstzrange,p_process uuid,p_metric text,p_bucket jsonb,p_after bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
 process_filter uuid; version_filter uuid; stage_filter uuid; mode_filter text; count_filter text; outcome_filter text;
BEGIN
 IF p_metric IN ('transitions','terminal_entries') THEN
  IF p_bucket<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid flow total bucket' USING errcode='22023';END IF;
 ELSIF p_metric='outcomes' THEN
  IF (p_bucket-'outcome')<>'{}'::jsonb OR jsonb_typeof(p_bucket->'outcome') IS DISTINCT FROM 'string' OR p_bucket->>'outcome' NOT IN ('success','failure','cancelled','other','unclassified') THEN RAISE EXCEPTION 'Invalid outcome bucket' USING errcode='22023';END IF;
  outcome_filter:=p_bucket->>'outcome';
 ELSIF p_metric IN ('process_sla','duration_by_mode') THEN
  IF NOT(p_bucket?&ARRAY['time_mode','count']) OR (p_bucket-ARRAY['time_mode','count'])<>'{}'::jsonb
  OR jsonb_typeof(p_bucket->'time_mode') IS DISTINCT FROM 'string' OR p_bucket->>'time_mode' NOT IN ('calendar','working')
  OR jsonb_typeof(p_bucket->'count') IS DISTINCT FROM 'string'
  OR (p_metric='process_sla' AND p_bucket->>'count' NOT IN ('measured','breached'))
  OR (p_metric='duration_by_mode' AND p_bucket->>'count' NOT IN ('terminals','lead_measured','cycle_measured')) THEN RAISE EXCEPTION 'Invalid completion bucket' USING errcode='22023';END IF;
  mode_filter:=p_bucket->>'time_mode';count_filter:=p_bucket->>'count';
 ELSIF p_metric IN ('stage_visits','stage_sla') THEN
  IF NOT(p_bucket?&ARRAY['process_id','version_id','stage_id','time_mode','count']) OR (p_bucket-ARRAY['process_id','version_id','stage_id','time_mode','count'])<>'{}'::jsonb
  OR EXISTS(SELECT 1 FROM jsonb_each(p_bucket) x WHERE x.key IN ('process_id','version_id','stage_id') AND (jsonb_typeof(x.value)<>'string' OR x.value#>>'{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
  OR jsonb_typeof(p_bucket->'time_mode') IS DISTINCT FROM 'string' OR p_bucket->>'time_mode' NOT IN ('calendar','working')
  OR jsonb_typeof(p_bucket->'count') IS DISTINCT FROM 'string'
  OR (p_metric='stage_visits' AND p_bucket->>'count' NOT IN ('visits','measured_visits'))
  OR (p_metric='stage_sla' AND p_bucket->>'count' NOT IN ('measured','breached')) THEN RAISE EXCEPTION 'Invalid visit bucket' USING errcode='22023';END IF;
  process_filter:=(p_bucket->>'process_id')::uuid;version_filter:=(p_bucket->>'version_id')::uuid;stage_filter:=(p_bucket->>'stage_id')::uuid;mode_filter:=p_bucket->>'time_mode';count_filter:=p_bucket->>'count';
 ELSE RAISE EXCEPTION 'Unsupported flow drilldown metric' USING errcode='22023';END IF;
 WITH ids AS MATERIALIZED (
  SELECT q.id AS request_id FROM private.crm_requests q
  WHERE (p_process IS NULL OR q.process_id=p_process)
   AND EXISTS(SELECT 1 FROM private.crm_request_events e WHERE e.request_id=q.id AND e.action='request.transitioned'
     AND e.created_at>=lower(period) AND e.created_at<upper(period) AND e.created_at<=cutoff)
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
  LIMIT 1001
 ), eligible AS MATERIALIZED (
  SELECT q.id,q.process_id,q.version_id,q.created_at,q.stage_id,q.revision,i.id AS initial_stage,v.analytics_policy AS policy
  FROM ids JOIN private.crm_requests q ON q.id=ids.request_id
  JOIN private.crm_process_versions v ON v.id=q.version_id AND v.process_id=q.process_id
  JOIN private.crm_process_stages i ON i.version_id=q.version_id AND i.is_initial
 ), work_budget AS MATERIALIZED (
  SELECT CASE WHEN (SELECT count(*) FROM ids)>1000 THEN true
   WHEN coalesce(sum(CASE WHEN policy->>'time_mode'='working' THEN greatest(0,ceil(extract(epoch FROM cutoff-created_at)/86400))+2 ELSE 0 END),0)>100000 THEN true
   ELSE private.crm_flow_event_budget_exceeded(coalesce(array_agg(id),ARRAY[]::uuid[])) END AS exceeded
  FROM eligible
 ), histories AS MATERIALIZED (
  SELECT q.*,h.total,h.min_rev,h.max_rev,h.valid_creation,h.valid_stages,h.flow_count,h.events
  FROM (SELECT * FROM eligible WHERE NOT (SELECT exceeded FROM work_budget)) q
  CROSS JOIN LATERAL (
   SELECT count(*) AS total,min(e.revision) AS min_rev,max(e.revision) AS max_rev,
    count(*) FILTER(WHERE e.revision=0 AND e.action='request.created')=1 AS valid_creation,
    coalesce(bool_and(CASE WHEN e.action='request.transitioned' THEN EXISTS(
     SELECT 1 FROM private.crm_process_transitions t WHERE t.version_id=q.version_id AND t.from_stage_id::text=e.changed_fields->>'from_stage_id' AND t.to_stage_id::text=e.changed_fields->>'to_stage_id'
    ) ELSE true END),true) AS valid_stages,
    count(*) FILTER(WHERE e.action='request.transitioned') AS flow_count,
    coalesce(jsonb_agg(jsonb_build_object('revision',e.revision,'from',e.changed_fields->>'from_stage_id','to',e.changed_fields->>'to_stage_id','at',e.created_at) ORDER BY e.revision) FILTER(WHERE e.action='request.transitioned' AND e.revision<=q.revision),'[]'::jsonb) AS events
   FROM (SELECT * FROM private.crm_request_events x WHERE x.request_id=q.id ORDER BY x.revision LIMIT 10001) e
  ) h
 ), reconstructed AS MATERIALIZED (
  SELECT h.*,CASE WHEN h.total-1=h.revision AND h.min_rev=0 AND h.max_rev=h.revision AND h.valid_creation AND h.valid_stages AND h.total<=10000
   THEN private.crm_flow_intervals(h.initial_stage::text,h.stage_id::text,h.created_at,h.events,cutoff) ELSE NULL END AS intervals
  FROM histories h WHERE NOT (SELECT exceeded FROM work_budget)
 ), cycle_starts AS MATERIALIZED (
  SELECT r.*, (SELECT min((a->>'entered')::timestamptz) FROM jsonb_array_elements(r.intervals) a WHERE a->>'stage_id'=r.policy->>'cycle_start_stage_id') AS cycle_started
  FROM reconstructed r
 ), visits AS MATERIALIZED (
  SELECT r.id,r.process_id,r.version_id,r.created_at,r.policy,r.cycle_started,(a->>'revision')::bigint AS event_revision,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'entered')::timestamptz AS entered,(a->>'departed')::timestamptz AS departed
  FROM cycle_starts r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS MATERIALIZED (
  SELECT v.*,s.name AS stage_name,d.name AS to_stage_name,d.is_terminal AS terminal,
    coalesce(v.policy->>'time_mode','calendar') AS time_mode,
    private.crm_policy_seconds(v.policy,v.entered,v.departed) AS seconds,
    (v.policy->'stage_sla_minutes'->>v.stage_id)::numeric*60 AS target_seconds
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_groups AS (
  SELECT DISTINCT process_id,version_id,stage_id,stage_name,time_mode FROM measured
 ), detail_values AS MATERIALIZED (
  -- Lead and cycle use exactly the aggregate completion definitions. Never round before comparison.
  SELECT m.*,
   CASE WHEN p_metric='process_sla' OR (p_metric='duration_by_mode' AND count_filter<>'cycle_measured')
    THEN private.crm_policy_seconds(m.policy,m.created_at,m.departed)
    WHEN p_metric='duration_by_mode' THEN private.crm_policy_seconds(m.policy,m.cycle_started,m.departed)
    ELSE m.seconds END AS actual_seconds,
   CASE WHEN p_metric='process_sla' THEN (m.policy->>'process_sla_minutes')::numeric*60
    WHEN p_metric='stage_sla' THEN m.target_seconds ELSE NULL END AS sla_target
  FROM measured m WHERE (p_metric NOT IN ('process_sla','duration_by_mode') OR (m.terminal AND m.time_mode=mode_filter))
 ), page AS MATERIALIZED (
  SELECT m.id,e.id AS event_id,q.number,q.created_at,m.event_revision,m.stage_name,m.to_stage_name,m.entered,m.departed,m.time_mode,m.seconds,m.actual_seconds,m.sla_target
  FROM detail_values m JOIN private.crm_request_events e ON e.request_id=m.id AND e.revision=m.event_revision AND e.action='request.transitioned'
  JOIN private.crm_requests q ON q.id=m.id
  WHERE (p_after IS NULL OR e.id>p_after)
   AND (p_metric NOT IN ('terminal_entries','outcomes') OR m.terminal)
   AND (p_metric<>'outcomes' OR coalesce(m.policy->'outcomes'->>m.to_stage_id,'unclassified')=outcome_filter)
   AND (p_metric NOT IN ('stage_visits','stage_sla') OR (m.process_id=process_filter AND m.version_id=version_filter AND m.stage_id=stage_filter::text AND m.time_mode=mode_filter))
   AND (p_metric<>'stage_visits' OR count_filter='visits' OR m.seconds IS NOT NULL)
   AND (p_metric<>'duration_by_mode' OR count_filter='terminals' OR m.actual_seconds IS NOT NULL)
   AND (p_metric NOT IN ('process_sla','stage_sla') OR (m.actual_seconds IS NOT NULL AND m.sla_target IS NOT NULL AND (count_filter='measured' OR m.actual_seconds>m.sla_target)))
   AND private.crm_has_request_permission_for_user(p_actor,'analytics.canonical_view',m.id)
   AND private.crm_has_request_permission_for_user(p_actor,'tasks.view_details',m.id)
   AND private.crm_has_request_permission_for_user(p_actor,'history.view',m.id)
  ORDER BY e.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY event_id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number::text,'created_at',created_at,'event_id',event_id::text,'event_revision',event_revision::text,'stage_name',stage_name,'to_stage_name',to_stage_name,'entered',entered,'departed',departed,'time_mode',time_mode,'seconds',round(seconds,3)::text)
  || CASE WHEN p_metric IN ('process_sla','stage_sla') THEN jsonb_build_object('actual_seconds',actual_seconds::text,'target_seconds',sla_target::text,'overrun_seconds',greatest(0,actual_seconds-sla_target)::text,'sla_breached',actual_seconds>sla_target)
    WHEN p_metric='duration_by_mode' THEN jsonb_build_object('actual_seconds',actual_seconds::text) ELSE '{}'::jsonb END ORDER BY event_id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT event_id::text FROM items ORDER BY event_id DESC LIMIT 1) ELSE NULL END,'as_of',cutoff),
  (SELECT count(*) FROM stage_groups),(SELECT count(*) FROM ids),
  (EXISTS(SELECT 1 FROM histories WHERE total>10000) OR (SELECT exceeded FROM work_budget))
 INTO result,groups,candidates,oversized FROM items;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_flow_drilldown(text,uuid,tstzrange,uuid,text,jsonb,bigint) FROM PUBLIC,anon,authenticated,service_role;

-- Live cohort or flow drill-down: explicit reporting and card visibility.
-- Only a fixed minimal identity projection; no dynamic fields, history, titles or descriptions.
CREATE FUNCTION public.local_crm_report_drilldown(p_token text,p_config jsonb,p_zone text,p_metric text,p_bucket jsonb,p_after text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); zone text; period tstzrange; a date; b date; pr uuid;
 day_filter date; group_id uuid; version_filter uuid; stage_filter uuid; process_filter uuid; state_filter text; result jsonb;
BEGIN
 PERFORM private.crm_validate_report_config(p_config);
 IF coalesce(p_config->>'period','fixed')<>'fixed'
 OR p_metric IS NULL OR NOT (p_config->'metrics'?p_metric) OR jsonb_typeof(p_bucket) IS DISTINCT FROM 'object' OR pg_column_size(p_bucket)>1024 THEN
  RAISE EXCEPTION 'Invalid drilldown' USING errcode='22023';END IF;
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 IF p_zone IS DISTINCT FROM zone THEN RAISE EXCEPTION 'Reporting timezone changed' USING errcode='40001';END IF;
 a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;pr:=(p_config->>'process_id')::uuid;
 period:=private.crm_analytics_period(a,b,zone);
 IF p_config->>'mode'='flow' THEN
  IF p_after IS NOT NULL AND (p_after !~ '^(0|[1-9][0-9]{0,18})$' OR p_after::numeric>9223372036854775807) THEN RAISE EXCEPTION 'Invalid event cursor' USING errcode='22023';END IF;
  RETURN private.crm_report_flow_drilldown(p_token,actor,period,pr,p_metric,p_bucket,p_after::bigint);
 END IF;
 IF p_after IS NOT NULL AND p_after !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Invalid request cursor' USING errcode='22023';END IF;
 IF p_metric IN ('created','open_now','terminal_now') THEN
  IF p_bucket<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid total bucket' USING errcode='22023';END IF;
  state_filter:=p_metric;
 ELSIF p_metric='created_by_day' THEN
  IF (p_bucket-'day')<>'{}'::jsonb OR jsonb_typeof(p_bucket->'day') IS DISTINCT FROM 'string' OR p_bucket->>'day' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'Invalid day bucket' USING errcode='22023';END IF;
  day_filter:=(p_bucket->>'day')::date;
  IF day_filter<a OR day_filter>=b THEN RAISE EXCEPTION 'Day outside period' USING errcode='22023';END IF;
  period:=private.crm_analytics_period(day_filter,day_filter+1,zone);
 ELSIF p_metric='stage_distribution' THEN
  IF NOT(p_bucket?&ARRAY['process_id','version_id','stage_id']) OR (p_bucket-ARRAY['process_id','version_id','stage_id'])<>'{}'::jsonb
  OR EXISTS(SELECT 1 FROM jsonb_each(p_bucket) x WHERE jsonb_typeof(x.value)<>'string' OR x.value#>>'{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RAISE EXCEPTION 'Invalid stage bucket' USING errcode='22023';END IF;
  process_filter:=(p_bucket->>'process_id')::uuid;version_filter:=(p_bucket->>'version_id')::uuid;stage_filter:=(p_bucket->>'stage_id')::uuid;
 ELSIF p_metric IN ('by_process','by_department','by_team') THEN
  IF NOT(p_bucket?&ARRAY['group_id','state']) OR (p_bucket-ARRAY['group_id','state'])<>'{}'::jsonb
  OR jsonb_typeof(p_bucket->'state') IS DISTINCT FROM 'string' OR p_bucket->>'state' NOT IN ('created','open_now','terminal_now')
  OR (p_bucket->'group_id'<>'null'::jsonb AND (jsonb_typeof(p_bucket->'group_id') IS DISTINCT FROM 'string' OR p_bucket->>'group_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RAISE EXCEPTION 'Invalid dimension bucket' USING errcode='22023';END IF;
  group_id:=(p_bucket->>'group_id')::uuid;state_filter:=p_bucket->>'state';
 ELSE RAISE EXCEPTION 'Unsupported drilldown metric' USING errcode='22023';END IF;
 WITH page AS MATERIALIZED (
  SELECT q.id,q.number,q.created_at FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period) AND (pr IS NULL OR q.process_id=pr)
   AND (p_after IS NULL OR q.id>p_after::uuid)
   AND (state_filter IS NULL OR state_filter='created' OR (state_filter='open_now' AND NOT s.is_terminal) OR (state_filter='terminal_now' AND s.is_terminal))
   AND (p_metric<>'stage_distribution' OR (q.process_id=process_filter AND q.version_id=version_filter AND q.stage_id=stage_filter))
   AND (p_metric<>'by_process' OR q.process_id IS NOT DISTINCT FROM group_id)
   AND (p_metric<>'by_department' OR q.department_id IS NOT DISTINCT FROM group_id)
   AND (p_metric<>'by_team' OR q.team_id IS NOT DISTINCT FROM group_id)
   AND private.crm_has_request_permission_for_user(actor,'analytics.canonical_view',q.id)
   AND private.crm_has_request_permission_for_user(actor,'tasks.view_details',q.id)
  ORDER BY q.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number::text,'created_at',created_at) ORDER BY id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END,'as_of',statement_timestamp()) INTO result FROM items;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text) TO service_role;

-- docs/e6/analytics-library.candidate.sql @ 5a9c46c1db477ab66c62b1f17844700788c83691 / b0949aee078416d366aca4eddaca902d41d3b7d7
-- E6.4b/5a: independent publication capabilities, personal/shared analytics library.
INSERT INTO public.app_permissions(key,label,group_name) VALUES
 ('analytics.publish_reports','Публиковать общие отчёты','Аналитика'),
 ('analytics.publish_dashboards','Публиковать общие дашборды','Аналитика') ON CONFLICT(key) DO NOTHING;
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key IN ('analytics.publish_reports','analytics.publish_dashboards') AND (p_scopes<>ARRAY[]::text[] AND p_scopes<>ARRAY['all']::text[] OR cardinality(p_processes)<>0) THEN RAISE EXCEPTION 'Publication permission is global capability' USING errcode='22023';END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;
CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards']::text[]; $function$;

CREATE OR REPLACE FUNCTION public.local_crm_role_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('slug',r.slug,'name',r.name,'active',r.active,
 'grants',coalesce((SELECT jsonb_agg(jsonb_build_object('key',g.permission_key,
 'scopes',coalesce((SELECT jsonb_agg(s.scope ORDER BY s.scope) FROM private.e1_task_permission_scopes s WHERE s.role_slug=r.slug AND s.permission_key=g.permission_key),'[]'::jsonb),
 'processes',coalesce((SELECT jsonb_agg(p.process_id ORDER BY p.process_id) FROM private.e1_task_permission_processes p WHERE p.role_slug=r.slug AND p.permission_key=g.permission_key),'[]'::jsonb))
 ORDER BY g.permission_key) FROM private.e1_role_permissions g WHERE g.role_slug=r.slug),'[]'::jsonb))
 ORDER BY r.name,r.slug) FROM public.app_roles r WHERE NOT r.is_system),'[]'::jsonb),
 'operations',coalesce((SELECT jsonb_agg(jsonb_build_object('key',p.key,'label',p.label,'group',p.group_name,
 'scopes',CASE WHEN p.key IN ('analytics.publish_reports','analytics.publish_dashboards') THEN '["all"]'::jsonb WHEN p.key='tasks.create' THEN '["created","team","department","process","all"]'::jsonb
 ELSE '["created","assigned","team","department","process","all"]'::jsonb END)
 ORDER BY array_position(private.crm_role_supported_operations(),p.key)) FROM public.app_permissions p
 WHERE p.key=ANY(private.crm_role_supported_operations())),'[]'::jsonb),
 'processes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'active',p.active)
 ORDER BY p.name,p.id) FROM private.e1_processes p),'[]'::jsonb));
END;
$f$;

CREATE TABLE private.crm_analytics_library(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 kind text NOT NULL CHECK(kind IN ('report','dashboard')),
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 120 AND name=btrim(name) AND name !~ '[[:cntrl:]]'),
 definition jsonb NOT NULL CHECK(jsonb_typeof(definition)='object'),
 audience jsonb NOT NULL DEFAULT '{"mode":"personal","roles":[],"teams":[],"departments":[]}' CHECK(jsonb_typeof(audience)='object'),
 archived boolean NOT NULL DEFAULT false,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX crm_analytics_library_name ON private.crm_analytics_library(owner_id,kind,lower(name)) WHERE NOT archived;
CREATE INDEX crm_analytics_library_owner ON private.crm_analytics_library(owner_id,id);
ALTER TABLE private.crm_analytics_library ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_analytics_library FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE private.crm_analytics_publication_events(
 item_id uuid NOT NULL REFERENCES private.crm_analytics_library(id),
 revision bigint NOT NULL,
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 action text NOT NULL CHECK(action IN ('create','update','publish','withdraw','archive','restore')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(item_id,revision)
);
ALTER TABLE private.crm_analytics_publication_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_analytics_publication_events FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_can_publish_analytics(p_user uuid,p_kind text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN private.e1_role_permissions g ON g.role_slug=r.slug
 JOIN private.e1_task_permission_scopes s ON s.role_slug=g.role_slug AND s.permission_key=g.permission_key AND s.scope='all'
 WHERE p.id=p_user AND p.active
 AND EXISTS(SELECT 1 FROM private.e1_role_permissions v WHERE v.role_slug=r.slug AND v.permission_key='analytics.canonical_view')
 AND g.permission_key=CASE p_kind WHEN 'report' THEN 'analytics.publish_reports' WHEN 'dashboard' THEN 'analytics.publish_dashboards' END)
$f$;
REVOKE ALL ON FUNCTION private.crm_can_publish_analytics(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_analytics_audience(a jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE k text; v jsonb; total int:=0;
BEGIN
 IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR pg_column_size(a)>16384 OR NOT(a ?& ARRAY['mode','roles','teams','departments']) OR (a-ARRAY['mode','roles','teams','departments'])<>'{}'::jsonb
 OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('personal','all','selected') THEN RAISE EXCEPTION 'Invalid audience' USING errcode='22023';END IF;
 FOREACH k IN ARRAY ARRAY['roles','teams','departments'] LOOP
  IF jsonb_typeof(a->k) IS DISTINCT FROM 'array' OR jsonb_array_length(a->k)>50 THEN RAISE EXCEPTION 'Invalid audience list' USING errcode='22023';END IF;
  total:=total+jsonb_array_length(a->k);
  IF (SELECT count(DISTINCT value) FROM jsonb_array_elements(a->k))<>jsonb_array_length(a->k) THEN RAISE EXCEPTION 'Duplicate audience member' USING errcode='22023';END IF;
  FOR v IN SELECT value FROM jsonb_array_elements(a->k) LOOP
   IF jsonb_typeof(v) IS DISTINCT FROM 'string' OR NOT (CASE k
    WHEN 'roles' THEN EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=v#>>'{}' AND r.active AND NOT r.is_system)
    WHEN 'teams' THEN EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.id::text=v#>>'{}' AND t.active)
    ELSE EXISTS(SELECT 1 FROM private.e1_departments d WHERE d.id::text=v#>>'{}' AND d.active) END)
   THEN RAISE EXCEPTION 'Invalid audience member' USING errcode='22023';END IF;
  END LOOP;
 END LOOP;
 IF total>50 OR (a->>'mode'='selected') IS DISTINCT FROM (total>0) THEN RAISE EXCEPTION 'Invalid audience selection' USING errcode='22023';END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_analytics_audience(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_analytics_definition(p_kind text,p_definition jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE tile jsonb;
BEGIN
 IF jsonb_typeof(p_definition) IS DISTINCT FROM 'object' OR pg_column_size(p_definition)>65536 THEN RAISE EXCEPTION 'Invalid analytics definition' USING errcode='22023';END IF;
 IF p_kind='report' THEN PERFORM private.crm_validate_report_config(p_definition);RETURN;END IF;
 IF p_kind IS DISTINCT FROM 'dashboard' OR NOT(p_definition ?& ARRAY['version','tiles']) OR (p_definition-ARRAY['version','tiles'])<>'{}'::jsonb OR p_definition->'version' IS DISTINCT FROM '1'::jsonb OR jsonb_typeof(p_definition->'tiles') IS DISTINCT FROM 'array' OR jsonb_array_length(p_definition->'tiles') NOT BETWEEN 1 AND 6 THEN RAISE EXCEPTION 'Invalid dashboard' USING errcode='22023';END IF;
 FOR tile IN SELECT value FROM jsonb_array_elements(p_definition->'tiles') LOOP
  IF jsonb_typeof(tile) IS DISTINCT FROM 'object' OR NOT(tile ?& ARRAY['id','title','width','config']) OR (tile-ARRAY['id','title','width','config'])<>'{}'::jsonb
   OR jsonb_typeof(tile->'id') IS DISTINCT FROM 'string' OR tile->>'id' !~ '^[A-Za-z0-9_-]{1,64}$'
   OR jsonb_typeof(tile->'title') IS DISTINCT FROM 'string' OR length(tile->>'title') NOT BETWEEN 1 AND 120 OR tile->>'title'<>btrim(tile->>'title') OR tile->>'title' ~ '[[:cntrl:]]'
   OR jsonb_typeof(tile->'width') IS DISTINCT FROM 'string' OR tile->>'width' NOT IN ('half','full') THEN RAISE EXCEPTION 'Invalid dashboard tile' USING errcode='22023';END IF;
  PERFORM private.crm_validate_report_config(tile->'config');
 END LOOP;
 IF (SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(p_definition->'tiles') x)<>jsonb_array_length(p_definition->'tiles') THEN RAISE EXCEPTION 'Duplicate tile identity' USING errcode='22023';END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_analytics_definition(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_analytics_audience_matches(p_user uuid,a jsonb)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active WHERE p.id=p_user AND p.active AND
 (a->>'mode'='all' OR (a->>'mode'='selected' AND (
 (a->'roles')?p.role
 OR EXISTS(SELECT 1 FROM private.e1_team_members m JOIN private.e1_teams t ON t.id=m.team_id AND t.active JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE m.user_id=p.id AND m.active AND (a->'teams')?t.id::text)
 OR EXISTS(SELECT 1 FROM private.e1_department_members m JOIN private.e1_departments d ON d.id=m.department_id AND d.active WHERE m.user_id=p.id AND m.active AND (a->'departments')?d.id::text)))))
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_audience_matches(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_analytics_library_visible(p_user uuid,r private.crm_analytics_library)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT r.owner_id=p_user OR (NOT r.archived AND private.crm_can_publish_analytics(r.owner_id,r.kind) AND private.crm_analytics_audience_matches(p_user,r.audience))
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_library_visible(uuid,private.crm_analytics_library) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_analytics_library_snapshot(p_user uuid,r private.crm_analytics_library)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('id',r.id,'kind',r.kind,'name',r.name,'definition',r.definition,'shared',r.audience->>'mode'<>'personal','archived',r.archived,'revision',r.revision::text,'owned',r.owner_id=p_user,'audience',CASE WHEN r.owner_id=p_user THEN r.audience ELSE NULL END)
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_library_snapshot(uuid,private.crm_analytics_library) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_library_list(p_token text,p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb;
BEGIN
 WITH page AS MATERIALIZED(SELECT r AS item,r.id FROM private.crm_analytics_library r WHERE (p_after IS NULL OR r.id>p_after) AND private.crm_analytics_library_visible(actor,r) ORDER BY r.id LIMIT 51),
 items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(private.crm_analytics_library_snapshot(actor,item) ORDER BY id),'[]'::jsonb),
 'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END,
 'can_publish_reports',private.crm_can_publish_analytics(actor,'report'),'can_publish_dashboards',private.crm_can_publish_analytics(actor,'dashboard')) INTO result FROM items;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_list(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_list(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_analytics_audience_options(p_token text,p_kind text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token);
BEGIN
 IF NOT private.crm_can_publish_analytics(actor,p_kind) THEN RAISE EXCEPTION 'Publication denied' USING errcode='42501';END IF;
 -- Bounded directory metadata; explicit publication capability is required.
 IF (SELECT count(*) FROM public.app_roles WHERE active AND NOT is_system)>200 OR (SELECT count(*) FROM private.e1_departments WHERE active)>200 OR (SELECT count(*) FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.active)>200 THEN RAISE EXCEPTION 'Audience directory limit' USING errcode='22023';END IF;
 RETURN jsonb_build_object(
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',slug,'name',name) ORDER BY name,slug) FROM public.app_roles WHERE active AND NOT is_system),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name||' · '||d.name) ORDER BY d.name,t.name,t.id) FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.active),'[]'::jsonb),
 'departments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY name,id) FROM private.e1_departments WHERE active),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_audience_options(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_audience_options(text,text) TO service_role;

CREATE FUNCTION public.local_crm_analytics_library_save(p_token text,p_id uuid,p_revision bigint,p_kind text,p_name text,p_definition jsonb,p_audience jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_library%ROWTYPE; nm text:=btrim(p_name); action text;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('report','dashboard') OR nm IS NULL OR length(nm) NOT BETWEEN 1 AND 120 OR nm ~ '[[:cntrl:]]' OR (p_id IS NULL)<>(p_revision IS NULL) OR p_revision<0 THEN RAISE EXCEPTION 'Invalid library identity' USING errcode='22023';END IF;
 PERFORM private.crm_validate_analytics_definition(p_kind,p_definition);
 PERFORM private.crm_validate_analytics_audience(p_audience);
 IF p_audience->>'mode'<>'personal' AND NOT private.crm_can_publish_analytics(actor,p_kind) THEN RAISE EXCEPTION 'Publication denied' USING errcode='42501';END IF;
 IF p_id IS NULL THEN
  IF (SELECT count(*) FROM private.crm_analytics_library WHERE owner_id=actor)>=100 OR (SELECT count(*) FROM private.crm_analytics_library WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Library limit' USING errcode='22023';END IF;
  INSERT INTO private.crm_analytics_library(owner_id,kind,name,definition,audience) VALUES(actor,p_kind,nm,p_definition,p_audience) RETURNING * INTO r;
  action:=CASE WHEN p_audience->>'mode'='personal' THEN 'create' ELSE 'publish' END;
 ELSE
  SELECT * INTO r FROM private.crm_analytics_library WHERE id=p_id AND owner_id=actor AND NOT archived AND kind=p_kind FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Library item unavailable' USING errcode='42501';END IF;
  IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Library item changed' USING errcode='40001';END IF;
  IF (r.name,r.definition,r.audience) IS NOT DISTINCT FROM (nm,p_definition,p_audience) THEN RETURN private.crm_analytics_library_snapshot(actor,r);END IF;
  action:=CASE WHEN p_audience->>'mode'<>'personal' THEN 'publish' WHEN r.audience->>'mode'<>'personal' THEN 'withdraw' ELSE 'update' END;
  UPDATE private.crm_analytics_library SET name=nm,definition=p_definition,audience=p_audience,revision=revision+1,updated_at=clock_timestamp() WHERE id=p_id RETURNING * INTO r;
 END IF;
 INSERT INTO private.crm_analytics_publication_events(item_id,revision,actor_id,action) VALUES(r.id,r.revision,actor,action);
 RETURN private.crm_analytics_library_snapshot(actor,r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_save(text,uuid,bigint,text,text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_save(text,uuid,bigint,text,text,jsonb,jsonb) TO service_role;

CREATE FUNCTION public.local_crm_analytics_library_archive(p_token text,p_id uuid,p_revision bigint,p_archived boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_library%ROWTYPE;
BEGIN
 IF p_revision IS NULL OR p_revision<0 OR p_archived IS NULL THEN RAISE EXCEPTION 'Invalid archive request' USING errcode='22023';END IF;
 SELECT * INTO r FROM private.crm_analytics_library WHERE id=p_id AND owner_id=actor FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Library item unavailable' USING errcode='42501';END IF;
 IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Library item changed' USING errcode='40001';END IF;
 IF r.archived=p_archived THEN RETURN private.crm_analytics_library_snapshot(actor,r);END IF;
 IF NOT p_archived THEN
  IF r.audience->>'mode'<>'personal' AND NOT private.crm_can_publish_analytics(actor,r.kind) THEN RAISE EXCEPTION 'Publication denied' USING errcode='42501';END IF;
  PERFORM private.crm_validate_analytics_audience(r.audience);
  IF (SELECT count(*) FROM private.crm_analytics_library WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Library limit' USING errcode='22023';END IF;
 END IF;
 UPDATE private.crm_analytics_library SET archived=p_archived,revision=revision+1,updated_at=clock_timestamp() WHERE id=p_id RETURNING * INTO r;
 INSERT INTO private.crm_analytics_publication_events(item_id,revision,actor_id,action) VALUES(r.id,r.revision,actor,CASE WHEN p_archived THEN 'archive' ELSE 'restore' END);
 RETURN private.crm_analytics_library_snapshot(actor,r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_archive(text,uuid,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_archive(text,uuid,bigint,boolean) TO service_role;

-- Dashboard filters are temporary, never modify a definition or its grants.
CREATE FUNCTION private.crm_dashboard_filter_config(cfg jsonb,filters jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF filters IS NULL THEN RETURN cfg;END IF;
 IF jsonb_typeof(filters) IS DISTINCT FROM 'object' OR pg_column_size(filters)>1024 OR (filters-ARRAY['period','from','until','process_id'])<>'{}'::jsonb THEN
  RAISE EXCEPTION 'Invalid dashboard filters' USING errcode='22023';END IF;
 IF filters?'period' THEN
  IF jsonb_typeof(filters->'period') IS DISTINCT FROM 'string' OR filters->>'period' NOT IN ('fixed','current_month','previous_month','last_7_days','last_30_days') THEN RAISE EXCEPTION 'Invalid dashboard period' USING errcode='22023';END IF;
  IF filters->>'period'='fixed' THEN
   IF jsonb_typeof(filters->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(filters->'until') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid dashboard dates' USING errcode='22023';END IF;
  ELSIF filters?'from' OR filters?'until' THEN RAISE EXCEPTION 'Unexpected dashboard dates' USING errcode='22023';END IF;
 ELSIF filters?'from' OR filters?'until' THEN RAISE EXCEPTION 'Missing dashboard period' USING errcode='22023';END IF;
 IF filters?'process_id' THEN
  IF jsonb_typeof(filters->'process_id') IS DISTINCT FROM 'string' OR filters->>'process_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Invalid dashboard process' USING errcode='22023';END IF;
  IF cfg->>'process_id' IS NOT NULL AND cfg->>'process_id'<>filters->>'process_id' THEN RAISE EXCEPTION 'Dashboard process conflicts with tile' USING errcode='22023';END IF;
 END IF;
 RETURN cfg||filters;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_dashboard_filter_config(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Shared resolver: calculation and every drilldown page use identical audience/revision checks.
CREATE FUNCTION private.crm_library_effective_config(p_token text,p_id uuid,p_revision bigint,p_tile text,p_filters jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); r private.crm_analytics_library%ROWTYPE; cfg jsonb;
BEGIN
 SELECT * INTO r FROM private.crm_analytics_library WHERE id=p_id AND NOT archived AND private.crm_analytics_library_visible(actor,crm_analytics_library);
 IF NOT FOUND THEN RAISE EXCEPTION 'Library item unavailable' USING errcode='42501';END IF;
 IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Library item changed' USING errcode='40001';END IF;
 IF r.kind='report' AND p_tile IS NULL THEN cfg:=r.definition;
 ELSIF r.kind='dashboard' AND p_tile IS NOT NULL THEN SELECT t->'config' INTO cfg FROM jsonb_array_elements(r.definition->'tiles') t WHERE t->>'id'=p_tile;END IF;
 IF cfg IS NULL THEN RAISE EXCEPTION 'Invalid tile' USING errcode='22023';END IF;
 IF p_filters IS NOT NULL AND r.kind<>'dashboard' THEN RAISE EXCEPTION 'Filters require a dashboard' USING errcode='22023';END IF;
 cfg:=private.crm_dashboard_filter_config(cfg,p_filters);
 RETURN cfg;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_library_effective_config(text,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_library_run(p_token text,p_id uuid,p_revision bigint,p_tile text DEFAULT NULL,p_filters jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE cfg jsonb;
BEGIN
 cfg:=private.crm_library_effective_config(p_token,p_id,p_revision,p_tile,p_filters);
 RETURN jsonb_build_object('config',cfg,'result',public.local_crm_report_run(p_token,cfg));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_run(text,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_run(text,uuid,bigint,text,jsonb) TO service_role;

-- The browser cannot supply a replacement report config or a historical relative-period clock.
CREATE FUNCTION public.local_crm_analytics_library_drilldown(p_token text,p_id uuid,p_revision bigint,p_tile text,p_filters jsonb,p_from date,p_until date,p_zone text,p_metric text,p_bucket jsonb,p_after text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE cfg jsonb; zone text; a date; b date; bounds date[];
BEGIN
 cfg:=private.crm_library_effective_config(p_token,p_id,p_revision,p_tile,p_filters);
 PERFORM private.crm_validate_report_config(cfg);
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 IF p_zone IS DISTINCT FROM zone THEN RAISE EXCEPTION 'Reporting timezone changed' USING errcode='40001';END IF;
 a:=(cfg->>'from')::date;b:=(cfg->>'until')::date;
 IF coalesce(cfg->>'period','fixed')<>'fixed' THEN
  bounds:=private.crm_report_relative_bounds(cfg->>'period',statement_timestamp(),zone);
  a:=bounds[1];b:=bounds[2];
 END IF;
 IF p_from IS DISTINCT FROM a OR p_until IS DISTINCT FROM b THEN RAISE EXCEPTION 'Report period changed; recalculate' USING errcode='40001';END IF;
 cfg:=cfg||jsonb_build_object('period','fixed','from',a,'until',b);
 RETURN public.local_crm_report_drilldown(p_token,cfg,zone,p_metric,p_bucket,p_after);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,text) TO service_role;

DO $check$ BEGIN
 IF to_regclass('private.crm_analytics_library') IS NULL OR to_regclass('private.crm_analytics_reports') IS NULL OR to_regclass('private.crm_system_settings') IS NULL THEN RAISE EXCEPTION 'Missing release tables';END IF;
 IF NOT has_function_privilege('service_role','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('anon','public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,text)','EXECUTE') THEN RAISE EXCEPTION 'E6 ACL';END IF;
 IF has_function_privilege('service_role','private.crm_report_flow_drilldown(text,uuid,tstzrange,uuid,text,jsonb,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Private helper ACL';END IF;
 IF (SELECT count(*) FROM public.app_users)<>1 OR EXISTS(SELECT 1 FROM private.crm_requests) OR EXISTS(SELECT 1 FROM private.crm_request_events) THEN RAISE EXCEPTION 'Unexpected data change';END IF;
END $check$;
