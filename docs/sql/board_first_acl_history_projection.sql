-- Request read projections: preserve the event log, but never disclose
-- historical stage identifiers/completion detail outside current board access.
-- History is evaluated with current permissions, not reconstructed past grants.
CREATE FUNCTION private.crm_history_stage_visible(p_user uuid,p_request uuid,p_stage text,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=''
AS $f$
 SELECT coalesce(private.crm_acl_owner(p_user) OR EXISTS(
  SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages s ON s.version_id=q.version_id
   JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
  WHERE q.id=p_request AND s.id::text=p_stage
   AND private.crm_acl_at_stage(p_user,q.id,pb.board_id,s.id,'tasks.view_details')
   AND private.crm_acl_at_stage(p_user,q.id,pb.board_id,s.id,'history.view')
   AND (p_board IS NULL OR p_board=pb.board_id OR (
    private.crm_acl_at_stage(p_user,q.id,p_board,s.id,'tasks.view_details')
    AND private.crm_acl_at_stage(p_user,q.id,p_board,s.id,'history.view')))),false);
$f$;
REVOKE ALL ON FUNCTION private.crm_history_stage_visible(uuid,uuid,text,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_request_history_page(p_token text,p_request uuid,p_limit integer,p_before bigint,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=''
AS $f$
DECLARE actor uuid:=private.local_actor(p_token); v_items jsonb; v_next text;
BEGIN
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_acl_request_allowed(actor,'history.view',p_request,p_board)
 OR NOT private.crm_acl_request_allowed(actor,'tasks.view_details',p_request,p_board)
 OR (p_board IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.crm_requests q
 JOIN private.crm_boards b ON b.id=p_board AND b.active
 JOIN private.crm_board_stage_map m ON m.board_id=b.id AND m.stage_id=q.stage_id
 WHERE q.id=p_request))
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid history page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('revision',x.revision::text,'action',x.action,
  'actor_name',x.full_name,'created_at',x.created_at,'details',
  CASE WHEN x.action IN ('request.transitioned','request.transition.approved','request.transition.approval_withdrawn')
   AND (private.crm_acl_owner(actor) OR (
      (x.changed_fields->>'from_stage_id' IS NOT NULL OR x.changed_fields->>'to_stage_id' IS NOT NULL)
      AND (x.changed_fields->>'from_stage_id' IS NULL OR private.crm_history_stage_visible(actor,p_request,x.changed_fields->>'from_stage_id',p_board))
      AND (x.changed_fields->>'to_stage_id' IS NULL OR private.crm_history_stage_visible(actor,p_request,x.changed_fields->>'to_stage_id',p_board))))
  THEN jsonb_strip_nulls(jsonb_build_object('from_stage_id',x.changed_fields->'from_stage_id',
   'to_stage_id',x.changed_fields->'to_stage_id','completion_mode',x.changed_fields->'completion_mode',
   'completion_confirmed',x.changed_fields->'completion_confirmed','completion_required',x.changed_fields->'completion_required'))
  ELSE '{}'::jsonb END) ORDER BY x.revision DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT e.revision,e.action,e.created_at,e.changed_fields,p.full_name
  FROM private.crm_request_events e JOIN public.profiles p ON p.id=e.actor_id
  WHERE e.request_id=p_request AND (p_before IS NULL OR e.revision<p_before)
  ORDER BY e.revision DESC LIMIT p_limit+1) x;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'revision'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_request_history_page(text,uuid,integer,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_request_history(p_token text,p_request uuid,p_limit integer,p_before bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$ SELECT private.crm_request_history_page(p_token,p_request,p_limit,p_before,NULL::uuid) $f$;
REVOKE ALL ON FUNCTION public.local_crm_request_history(text,uuid,integer,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_history(text,uuid,integer,bigint) TO service_role;

DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_request_detail(text,uuid)'::regprocedure) INTO STRICT def;
 anchor:=' ''can_view_wip_audit'',private.crm_has_request_permission(p_token,''requests.wip_audit_view'',q.id),';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected request detail projection'; END IF;
 def:=replace(def,anchor,$projection$ 'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),
 'can_view_history',private.crm_has_request_permission(p_token,'history.view',q.id),
 'can_view_participants',private.crm_has_request_permission(p_token,'tasks.assign',q.id),
$projection$||anchor);
 EXECUTE def;
END;
$migration$;

DO $migration$
DECLARE def text; pair record;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_request_in_board(text,uuid,uuid,text,jsonb)'::regprocedure) INTO STRICT def;
 FOR pair IN SELECT * FROM (VALUES
 ($old$ IF NOT FOUND OR NOT private.crm_acl_board_visible_for_user(p_board,actor)$old$,
  $new$ IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 OR NOT private.crm_acl_board_visible_for_user(p_board,actor)$new$),
 ($old$   'can_view_wip_audit',(result->>'can_view_wip_audit')::boolean AND private.crm_acl_request_allowed(actor,'requests.wip_audit_view',p_request,p_board),$old$,
  $new$   'can_view_history',(result->>'can_view_history')::boolean AND private.crm_acl_request_allowed(actor,'history.view',p_request,p_board),
   'can_view_participants',(result->>'can_view_participants')::boolean AND private.crm_acl_request_allowed(actor,'tasks.assign',p_request,p_board),
   'can_view_wip_audit',(result->>'can_view_wip_audit')::boolean AND private.crm_acl_request_allowed(actor,'requests.wip_audit_view',p_request,p_board),$new$),
 ($old$  RETURN public.local_crm_request_history(p_token,p_request,(p_args->>'limit')::int,(p_args->>'before')::bigint);$old$,
  $new$  RETURN private.crm_request_history_page(p_token,p_request,(p_args->>'limit')::int,(p_args->>'before')::bigint,p_board);$new$)
 ) AS v(old_text,new_text)
 LOOP
  IF (length(def)-length(replace(def,pair.old_text,'')))/length(pair.old_text)<>1
  THEN RAISE EXCEPTION 'Unexpected request context anchor'; END IF;
  def:=replace(def,pair.old_text,pair.new_text);
 END LOOP;
 EXECUTE def;
END;
$migration$;
-- Existing WIP reason access remains governed by requests.wip_audit_view.
-- No raw changed_fields or historical custom field values are returned.
