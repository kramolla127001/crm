-- Request assignment: use the same primary/selected-board restrictions for
-- candidate enumeration and writes. Keep existing assigned participants visible
-- so invalid assignments can be removed; do not grant any new employee rights.
CREATE FUNCTION private.crm_acl_participant_in_context(p_request uuid,p_user uuid,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT private.crm_participant_eligible(p_request,p_user)
 AND (p_board IS NULL OR EXISTS(
  SELECT 1 FROM private.crm_requests q JOIN private.crm_boards b ON b.id=p_board
  WHERE q.id=p_request AND b.active
  AND private.crm_acl_board_visible_for_user(p_board,p_user)
  AND private.crm_acl_version_configured(p_board,p_user,q.version_id)));
$f$;
CREATE FUNCTION private.crm_acl_responsible_in_context(p_request uuid,p_user uuid,p_stage uuid,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT private.crm_acl_participant_in_context(p_request,p_user,p_board)
 AND private.crm_acl_candidate_stage(p_request,p_user,p_stage)
 AND (p_board IS NULL OR private.crm_acl_at_stage(p_user,p_request,p_board,p_stage,'tasks.view_details',true));
$f$;
REVOKE ALL ON FUNCTION private.crm_acl_participant_in_context(uuid,uuid,uuid),
 private.crm_acl_responsible_in_context(uuid,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

-- Candidate account/role state must be stable through the assignment write.
CREATE FUNCTION private.crm_lock_assignment_candidate(p_user uuid)
RETURNS void LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE v_role text;
BEGIN
 BEGIN
  PERFORM 1 FROM public.app_users WHERE id=p_user FOR SHARE NOWAIT;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee unavailable' USING errcode='42501'; END IF;
  SELECT role INTO v_role FROM public.profiles WHERE id=p_user FOR SHARE NOWAIT;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee unavailable' USING errcode='42501'; END IF;
  PERFORM 1 FROM public.app_roles WHERE slug=v_role FOR SHARE NOWAIT;
  IF NOT FOUND THEN RAISE EXCEPTION 'Employee unavailable' USING errcode='42501'; END IF;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'Employee eligibility changed; refresh and retry' USING errcode='40001';
 END;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_lock_assignment_candidate(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_request_participant_page(p_token text,p_request uuid,p_limit integer,p_offset integer,p_board uuid,p_to_stage uuid)
RETURNS jsonb LANGUAGE plpgsql SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; v_items jsonb; v_next integer; v_edit boolean; v_stage uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 1000000
 THEN RAISE EXCEPTION 'Invalid participant page' USING errcode='22023'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR SHARE;
 IF NOT FOUND OR NOT private.crm_acl_request_allowed(actor,'tasks.view_details',p_request,p_board)
 OR NOT private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board)
 OR (p_board IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.crm_boards b
  JOIN private.crm_board_stage_map m ON m.board_id=b.id WHERE b.id=p_board AND b.active AND m.stage_id=q.stage_id))
 THEN RAISE EXCEPTION 'Assignment access denied' USING errcode='42501'; END IF;
 SELECT v.published_at IS NOT NULL AND NOT s.is_terminal INTO v_edit
 FROM private.crm_process_versions v JOIN private.crm_process_stages s ON s.version_id=v.id
 WHERE v.id=q.version_id AND s.id=q.stage_id;
 v_stage:=coalesce(p_to_stage,q.stage_id);
 IF p_to_stage IS NOT NULL THEN
  IF NOT coalesce(v_edit,false) OR NOT private.crm_acl_request_transition_allowed(actor,p_request,p_to_stage,p_board)
   OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.id=p_to_stage AND s.version_id=q.version_id AND NOT s.is_terminal)
   OR (p_board IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map m WHERE m.board_id=p_board AND m.stage_id=p_to_stage))
  THEN RAISE EXCEPTION 'Target unavailable' USING errcode='42501'; END IF;
 END IF;
 -- Filter before pagination, not after. A handoff lists assigned and eligible
 -- candidates for the selected destination, not the current stage.
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.full_name,'assigned',x.assigned,
  'can_add',x.can_add,'can_be_responsible',x.can_be_responsible) ORDER BY x.assigned DESC,x.full_name,x.id),'[]'::jsonb)
 INTO v_items FROM (
  SELECT p.id,p.full_name,a.assigned,
   coalesce(v_edit,false) AND p_to_stage IS NULL AND p.id<>actor AND e.participant_ok AS can_add,
   coalesce(v_edit,false) AND a.assigned AND e.responsible_ok AS can_be_responsible
  FROM public.profiles p
  CROSS JOIN LATERAL (SELECT EXISTS(SELECT 1 FROM private.crm_request_participants m
    WHERE m.request_id=p_request AND m.user_id=p.id) AS assigned) a
  CROSS JOIN LATERAL (SELECT private.crm_acl_participant_in_context(p_request,p.id,p_board) AS participant_ok,
    private.crm_acl_responsible_in_context(p_request,p.id,v_stage,p_board) AS responsible_ok) e
  WHERE (p_to_stage IS NULL AND (a.assigned OR (coalesce(v_edit,false) AND p.id<>actor AND e.participant_ok)))
   OR (p_to_stage IS NOT NULL AND a.assigned AND e.responsible_ok)
  ORDER BY a.assigned DESC,p.full_name,p.id LIMIT p_limit+1 OFFSET p_offset
 ) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=p_offset+p_limit; END IF;
 RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'revision',q.revision::text,'editable',coalesce(v_edit,false));
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_request_participant_page(text,uuid,integer,integer,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_request_participants(p_token text,p_request uuid,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_participant_page(p_token,p_request,p_limit,p_offset,NULL::uuid,NULL::uuid) $f$;

CREATE FUNCTION public.local_crm_request_handoff_candidates(p_token text,p_request uuid,p_to_stage uuid,p_limit integer,p_offset integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF p_to_stage IS NULL THEN RAISE EXCEPTION 'Target required' USING errcode='22023'; END IF;
 RETURN private.crm_request_participant_page(p_token,p_request,p_limit,p_offset,NULL::uuid,p_to_stage);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_participants(text,uuid,integer,integer),
 public.local_crm_request_handoff_candidates(text,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_participants(text,uuid,integer,integer),
 public.local_crm_request_handoff_candidates(text,uuid,uuid,integer,integer) TO service_role;

-- Patch only known anchors. Existing revision/WIP/transition/field/audit
-- handling remains authoritative in the canonical mutation RPCs.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_request_participant_set(text,uuid,bigint,uuid,boolean)'::regprocedure) INTO STRICT def;
 anchor:=' IF p_active AND (p_user=v_actor OR NOT private.crm_participant_eligible(p_request,p_user))';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected participant guard'; END IF;
 EXECUTE replace(def,anchor,' IF p_active THEN PERFORM private.crm_lock_assignment_candidate(p_user); END IF;'||chr(10)||anchor);
 SELECT pg_get_functiondef('public.local_crm_request_detail(text,uuid)'::regprocedure) INTO STRICT def;
 anchor:='''needs_review'',NOT private.crm_participant_eligible(q.id,z.user_id)';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected responsible projection'; END IF;
 EXECUTE replace(def,anchor,'''needs_review'',NOT private.crm_acl_responsible_in_context(q.id,z.user_id,q.stage_id,NULL::uuid)');
END;
$migration$;

DO $migration$
DECLARE def text; pair record;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_request_in_board(text,uuid,uuid,text,jsonb)'::regprocedure) INTO STRICT def;
 FOR pair IN SELECT * FROM (VALUES
 ($old$ RETURN public.local_crm_request_participants(p_token,p_request,(p_args->>'limit')::int,(p_args->>'offset')::int);$old$,
  $new$ RETURN private.crm_request_participant_page(p_token,p_request,(p_args->>'limit')::int,(p_args->>'offset')::int,p_board,(p_args->>'to_stage_id')::uuid);$new$),
 ($old$  RETURN public.local_crm_request_participant_set(p_token,p_request,rev,(p_args->>'user_id')::uuid,(p_args->>'active')::boolean);$old$,
  $new$  IF (p_args->>'active')::boolean IS TRUE THEN
   PERFORM private.crm_lock_assignment_candidate((p_args->>'user_id')::uuid);
   IF NOT private.crm_acl_participant_in_context(p_request,(p_args->>'user_id')::uuid,p_board)
   THEN RAISE EXCEPTION 'Participant unavailable in selected board' USING errcode='42501'; END IF;
  END IF;
  RETURN public.local_crm_request_participant_set(p_token,p_request,rev,(p_args->>'user_id')::uuid,(p_args->>'active')::boolean);$new$),
 ($old$  RETURN public.local_crm_request_responsibles_set(p_token,p_request,rev,employees,reason);$old$,
  $new$  PERFORM private.crm_lock_assignment_candidate(e) FROM unnest(private.crm_normalize_responsibles(employees)) e;
  IF EXISTS(SELECT 1 FROM unnest(employees) e WHERE NOT private.crm_acl_responsible_in_context(p_request,e,q.stage_id,p_board))
  THEN RAISE EXCEPTION 'Responsible unavailable in selected board' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_responsibles_set(p_token,p_request,rev,employees,reason);$new$),
 ($old$  RETURN public.local_crm_request_handoff_many(p_token,p_request,rev,target,(p_args->>'confirmed')::boolean,employees,reason);$old$,
  $new$  PERFORM private.crm_lock_assignment_candidate(e) FROM unnest(private.crm_normalize_responsibles(employees)) e;
  IF EXISTS(SELECT 1 FROM unnest(employees) e WHERE NOT private.crm_acl_responsible_in_context(p_request,e,target,p_board))
  THEN RAISE EXCEPTION 'Responsible unavailable on target stage in selected board' USING errcode='42501'; END IF;
  RETURN public.local_crm_request_handoff_many(p_token,p_request,rev,target,(p_args->>'confirmed')::boolean,employees,reason);$new$),
 ($old$  RETURN result||jsonb_build_object('completion_options',items);$old$,
  $new$  result:=result||jsonb_build_object('completion_options',items);
  SELECT coalesce(jsonb_agg(x.item||jsonb_build_object('needs_review',NOT private.crm_acl_responsible_in_context(
   p_request,(x.item->>'id')::uuid,q.stage_id,p_board)) ORDER BY x.ord),'[]'::jsonb) INTO items
  FROM jsonb_array_elements(result->'stage_responsibles') WITH ORDINALITY x(item,ord);
  RETURN result||jsonb_build_object('stage_responsibles',items);$new$)
 ) AS v(old_text,new_text)
 LOOP
  IF (length(def)-length(replace(def,pair.old_text,'')))/length(pair.old_text)<>1
  THEN RAISE EXCEPTION 'Unexpected board request context anchor'; END IF;
  def:=replace(def,pair.old_text,pair.new_text);
 END LOOP;
 EXECUTE def;
END;
$migration$;
