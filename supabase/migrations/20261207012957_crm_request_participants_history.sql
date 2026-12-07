BEGIN;
-- Canonical participant administration and scoped history.
-- No seed grants. Assign is a separate access-delegating capability.
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(
 p_token text,p_expected_revision bigint,p_role text,p_key text,
 p_scopes text[],p_processes uuid[]
) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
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
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view']))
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
$e1$;
CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
RETURNS text[] LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view']::text[]; $f$;

CREATE FUNCTION private.crm_participant_eligible(p_request uuid,p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(
 SELECT 1 FROM private.crm_requests q JOIN public.profiles p ON p.id=p_user AND p.active
 JOIN public.app_roles r ON r.slug=p.role AND r.active AND NOT r.is_system
 JOIN public.app_users u ON u.id=p.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now())
 WHERE q.id=p_request AND p.role NOT IN ('superuser','pending')
 AND (q.team_id IS NOT NULL AND EXISTS(SELECT 1 FROM private.e1_team_members m
 JOIN private.e1_teams t ON t.id=m.team_id AND t.active JOIN private.e1_departments d ON d.id=t.department_id AND d.active
 WHERE m.team_id=q.team_id AND m.user_id=p.id AND m.active)
 OR q.team_id IS NULL AND (q.department_id IS NULL OR EXISTS(SELECT 1 FROM private.e1_department_members m
 JOIN private.e1_departments d ON d.id=m.department_id AND d.active WHERE m.department_id=q.department_id AND m.user_id=p.id AND m.active)))
 );
$f$;
REVOKE ALL ON FUNCTION private.crm_participant_eligible(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_request_participants(p_token text,p_request uuid,p_limit integer,p_offset integer)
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name,'assigned',x.assigned,'can_add',x.can_add)
 ORDER BY x.assigned DESC,x.full_name,x.id),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id,p.full_name, EXISTS(SELECT 1 FROM private.crm_request_participants m WHERE m.request_id=p_request AND m.user_id=p.id) assigned,
 v_edit AND p.id<>v_actor AND private.crm_participant_eligible(p_request,p.id) can_add
 FROM public.profiles p WHERE EXISTS(SELECT 1 FROM private.crm_request_participants m WHERE m.request_id=p_request AND m.user_id=p.id)
 OR (v_edit AND p.id<>v_actor AND private.crm_participant_eligible(p_request,p.id))
 ORDER BY assigned DESC,p.full_name,p.id LIMIT p_limit+1 OFFSET p_offset) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'revision',v_revision::text,'editable',v_edit);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_participants(text,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_participants(text,uuid,integer,integer) TO service_role;

CREATE FUNCTION public.local_crm_request_participant_set(p_token text,p_request uuid,p_expected_revision bigint,p_user uuid,p_active boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE; v_revision bigint; v_exists boolean;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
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

CREATE FUNCTION public.local_crm_request_history(p_token text,p_request uuid,p_limit integer,p_before bigint)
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
 'details',CASE WHEN x.action='request.transitioned' THEN jsonb_build_object('from_stage_id',x.changed_fields->'from_stage_id','to_stage_id',x.changed_fields->'to_stage_id')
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

COMMIT;