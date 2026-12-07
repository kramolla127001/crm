-- Owner-only configuration of existing draft edges; isolated candidate.
BEGIN;
CREATE FUNCTION public.local_crm_transition_rules_set(
 p_token text,p_expected_revision bigint,p_version uuid,p_from uuid,p_to uuid,
 p_require_description boolean,p_require_participant boolean,p_require_confirmation boolean
) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_old jsonb; v_new jsonb; v_published timestamptz;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_require_description IS NULL OR p_require_participant IS NULL OR p_require_confirmation IS NULL
 THEN RAISE EXCEPTION 'Invalid transition rules' USING errcode='22023'; END IF;
 SELECT published_at INTO v_published FROM private.crm_process_versions WHERE id=p_version FOR UPDATE;
 IF NOT FOUND OR v_published IS NOT NULL THEN RAISE EXCEPTION 'Draft unavailable' USING errcode='55000'; END IF;
 SELECT jsonb_build_object('require_description',require_description,'require_participant',require_participant,'require_confirmation',require_confirmation)
 INTO v_old FROM private.crm_process_transitions
 WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown transition' USING errcode='22023'; END IF;
 v_new:=jsonb_build_object('require_description',p_require_description,'require_participant',p_require_participant,'require_confirmation',p_require_confirmation);
 UPDATE private.crm_process_transitions SET require_description=p_require_description,
 require_participant=p_require_participant,require_confirmation=p_require_confirmation
 WHERE version_id=p_version AND from_stage_id=p_from AND to_stage_id=p_to;
 RETURN private.e1_admin_record(v_actor,'transition.rules.set',p_version::text||':'||p_from::text||':'||p_to::text,v_old,v_new);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_transition_rules_set(text,bigint,uuid,uuid,uuid,boolean,boolean,boolean) TO service_role;
COMMIT;
