BEGIN;
-- Canonical request workspace reads. Every resource projection is scoped.
-- No grants, legacy task reads, or business data migration.
CREATE FUNCTION public.local_crm_request_list(p_token text,p_limit integer,p_before bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid request page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,
 'process_id',q.process_id,'process_name',q.process_name,'stage_id',q.stage_id,'stage_name',q.stage_name,
 'revision',q.revision::text,'terminal',q.terminal) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,s.name stage_name,r.revision,s.is_terminal terminal
 FROM private.crm_requests r JOIN private.e1_processes p ON p.id=r.process_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE (p_before IS NULL OR r.number<p_before)
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN
  v_items:=v_items-p_limit; v_next:=v_items->(p_limit-1)->>'number';
 END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_list(text,integer,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_list(text,integer,bigint) TO service_role;

-- A prospective context must pass the same creation authorization as the
-- mutation. No department/team directory or draft graph exposed otherwise.
CREATE FUNCTION public.local_crm_request_create_options(p_token text,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_items jsonb; v_next integer;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid options page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',q.process_id,'process_name',q.process_name,
 'department_id',q.department_id,'department_name',q.department_name,'team_id',q.team_id,'team_name',q.team_name)
 ORDER BY q.process_name,q.process_id,q.department_id NULLS FIRST,q.team_id NULLS FIRST),'[]'::jsonb) INTO v_items
 FROM (SELECT p.id process_id,p.name process_name,c.department_id,c.department_name,c.team_id,c.team_name
 FROM private.e1_processes p
 JOIN LATERAL (SELECT id FROM private.crm_process_versions WHERE process_id=p.id AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1) v ON true
 CROSS JOIN (
 SELECT null::uuid department_id,null::text department_name,null::uuid team_id,null::text team_name
 UNION ALL SELECT d.id,d.name,null::uuid,null::text FROM private.e1_departments d WHERE d.active
 UNION ALL SELECT d.id,d.name,t.id,t.name FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id WHERE t.active AND d.active
 ) c
 WHERE p.active AND private.crm_may_create_request(p_token,p.id,c.department_id,c.team_id)
 AND private.crm_validate_process_graph(v.id)
 ORDER BY p.name,p.id,c.department_id NULLS FIRST,c.team_id NULLS FIRST LIMIT p_limit+1 OFFSET p_offset) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_options(text,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_options(text,integer,integer) TO service_role;

-- Only the request view permission exposes card content or transition choices.
-- Mutation RPCs remain authoritative and repeat all checks under locks.
CREATE FUNCTION public.local_crm_request_detail(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_result jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'description',q.description,
 'priority',q.priority,'process_id',q.process_id,'process_name',p.name,'stage_id',q.stage_id,'stage_name',s.name,
 'version_id',q.version_id,'revision',q.revision::text,'terminal',s.is_terminal,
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

COMMIT;