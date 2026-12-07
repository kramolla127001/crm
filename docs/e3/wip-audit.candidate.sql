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
