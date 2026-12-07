-- E2 transition-specific authorization and conditions; isolated candidate.
-- Each edge requires its own explicitly assigned role access, in addition
-- to the existing request-scoped requests.transition capability.
BEGIN;
ALTER TABLE private.crm_process_transitions
 ADD COLUMN require_description boolean NOT NULL DEFAULT false,
 ADD COLUMN require_participant boolean NOT NULL DEFAULT false,
 ADD COLUMN require_confirmation boolean NOT NULL DEFAULT false;
CREATE TABLE private.crm_transition_role_grants (
 version_id uuid NOT NULL,
 from_stage_id uuid NOT NULL,
 to_stage_id uuid NOT NULL,
 role_slug text NOT NULL REFERENCES public.app_roles(slug) ON DELETE CASCADE,
 PRIMARY KEY(version_id,from_stage_id,to_stage_id,role_slug),
 FOREIGN KEY(version_id,from_stage_id,to_stage_id)
 REFERENCES private.crm_process_transitions(version_id,from_stage_id,to_stage_id)
);
ALTER TABLE private.crm_transition_role_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_transition_role_grants FROM PUBLIC,anon,authenticated,service_role;
-- Role grants are intentionally separate from immutable workflow topology.
-- Owner may revoke them for an already published process without republishing.
-- Conditions, however, belong to the immutable published version.

CREATE FUNCTION public.local_crm_transition_access_set(
 p_token text,p_expected_revision bigint,p_version uuid,p_from uuid,p_to uuid,p_roles text[]
) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old jsonb; v_roles text[];
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_transitions
 WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to)
 THEN RAISE EXCEPTION 'Unknown transition' USING errcode='22023'; END IF;
 IF p_roles IS NULL OR cardinality(p_roles)>256 OR array_position(p_roles,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_roles) s WHERE NOT EXISTS(
  SELECT 1 FROM public.app_roles r WHERE r.slug=s AND NOT r.is_system AND r.active))
 THEN RAISE EXCEPTION 'Invalid transition role selection' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_roles FROM unnest(p_roles) s;
 SELECT coalesce(jsonb_agg(role_slug ORDER BY role_slug),'[]'::jsonb) INTO v_old
 FROM private.crm_transition_role_grants WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to;
 DELETE FROM private.crm_transition_role_grants WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to;
 INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
 SELECT p_version,p_from,p_to,s FROM unnest(v_roles) s;
 RETURN private.e1_admin_record(v_actor,'transition.access.set',p_version::text||':'||p_from::text||':'||p_to::text,v_old,to_jsonb(v_roles));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[]) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[]) TO service_role;

-- Replace broad transition RPC with a fail-closed implementation.
-- A confirmation flag is explicit user intent, not extra authentication.
CREATE FUNCTION public.local_crm_request_transition_checked(
 p_token text,p_request uuid,p_expected_revision bigint,p_to_stage uuid,p_confirmed boolean
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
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
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_transition_checked(text,uuid,bigint,uuid,boolean) TO service_role;
-- Close the original broad RPC path entirely. No bypass through old signature.
DROP FUNCTION public.local_crm_request_transition(text,uuid,bigint,uuid);
COMMIT;
