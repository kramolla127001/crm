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
