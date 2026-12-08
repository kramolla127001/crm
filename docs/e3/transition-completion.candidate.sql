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
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR (v_e->>'completion_count') !~ '^[1-9][0-9]{0,2} THEN RAISE EXCEPTION 'Too many roles' USING errcode='22023'; END IF;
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

 OR (v_e->>'completion_count')::numeric>100))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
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
