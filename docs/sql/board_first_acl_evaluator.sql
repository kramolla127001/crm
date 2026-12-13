-- Preview: private ACL evaluator, not yet wired to request RPCs.
-- Never activate a subset of read/write paths. No existing authorization predicate is replaced here.
-- Saving a version explicitly enables inheritance for that version; a newly published version
-- must be configured before non-owner request access is possible. No automatic widening.
CREATE TABLE private.crm_board_acl_configured_versions (
 board_id uuid NOT NULL,
 profile_id uuid NOT NULL,
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id) ON DELETE CASCADE,
 PRIMARY KEY(board_id,profile_id,version_id),
 FOREIGN KEY(board_id,profile_id) REFERENCES private.crm_board_acl_profiles(board_id,id) ON DELETE CASCADE
);
ALTER TABLE private.crm_board_acl_configured_versions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_board_acl_configured_versions FROM PUBLIC,anon,authenticated,service_role;

-- Preserve already explicitly configured versions if rules were saved in the preceding iteration.
INSERT INTO private.crm_board_acl_configured_versions(board_id,profile_id,version_id)
SELECT board_id,profile_id,version_id FROM private.crm_board_acl_stage_operations
UNION SELECT board_id,profile_id,version_id FROM private.crm_board_acl_fields
UNION SELECT board_id,profile_id,version_id FROM private.crm_board_acl_transitions;

CREATE OR REPLACE FUNCTION public.local_crm_board_acl_detail_save(p_token text,p_expected_revision bigint,p_board uuid,p_profile uuid,p_version uuid,p_stage_rules jsonb,p_fields jsonb,p_transitions jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid; v_previous jsonb; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 PERFORM 1 FROM private.crm_boards WHERE id=p_board FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM private.crm_board_acl_profiles WHERE board_id=p_board AND id=p_profile FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version)) THEN RAISE EXCEPTION 'Unknown profile or unmapped version' USING ERRCODE='22023'; END IF;
 IF p_stage_rules IS NULL OR p_fields IS NULL OR p_transitions IS NULL OR jsonb_typeof(p_stage_rules)<>'array' OR jsonb_typeof(p_fields)<>'array' OR jsonb_typeof(p_transitions)<>'array'
 THEN RAISE EXCEPTION 'Invalid ACL arrays' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_stage_rules)>10000 OR jsonb_array_length(p_fields)>10000 OR jsonb_array_length(p_transitions)>4000
 THEN RAISE EXCEPTION 'ACL size limit' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_stage_rules) x WHERE jsonb_typeof(x)<>'object'
 OR NOT(x ?& ARRAY['stage_id','operation','scope','allowed']) OR jsonb_typeof(x->'stage_id')<>'string' OR jsonb_typeof(x->'operation')<>'string' OR jsonb_typeof(x->'scope')<>'string' OR jsonb_typeof(x->'allowed')<>'boolean'
 OR NOT((x->>'operation')=ANY(private.crm_board_acl_operation_keys())) OR x->>'operation' IN ('board.view','tasks.create')
 OR x->>'scope' NOT IN ('all','created','assigned','team','department')
 OR NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id::text=x->>'stage_id'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_stage_rules) x GROUP BY x->>'stage_id',x->>'operation',x->>'scope' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid stage operation' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_fields) x WHERE jsonb_typeof(x)<>'object'
 OR NOT(x ?& ARRAY['stage_id','field_key','access']) OR jsonb_typeof(x->'stage_id')<>'string' OR jsonb_typeof(x->'field_key')<>'string' OR jsonb_typeof(x->'access')<>'string'
 OR x->>'access' NOT IN ('hidden','read','edit')
 OR NOT EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id::text=x->>'stage_id')
 OR NOT EXISTS(SELECT 1 FROM private.crm_field_definitions f WHERE f.version_id=p_version AND f.field_key=x->>'field_key'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_fields) x GROUP BY x->>'stage_id',x->>'field_key' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid field rule' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_transitions) x WHERE jsonb_typeof(x)<>'object'
 OR NOT(x ?& ARRAY['from_stage_id','to_stage_id','allowed']) OR jsonb_typeof(x->'from_stage_id')<>'string' OR jsonb_typeof(x->'to_stage_id')<>'string' OR jsonb_typeof(x->'allowed')<>'boolean'
 OR NOT EXISTS(SELECT 1 FROM private.crm_process_transitions t JOIN private.crm_acl_mapped_stages(p_board,p_version) a ON a.stage_id=t.from_stage_id JOIN private.crm_acl_mapped_stages(p_board,p_version) b ON b.stage_id=t.to_stage_id WHERE t.version_id=p_version AND t.from_stage_id::text=x->>'from_stage_id' AND t.to_stage_id::text=x->>'to_stage_id'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_transitions) x GROUP BY x->>'from_stage_id',x->>'to_stage_id' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid transition rule' USING ERRCODE='22023'; END IF;
 v_previous:=private.crm_acl_version_rules(p_board,p_profile,p_version);
 DELETE FROM private.crm_board_acl_stage_operations WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version;
 DELETE FROM private.crm_board_acl_fields WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version;
 DELETE FROM private.crm_board_acl_transitions WHERE board_id=p_board AND profile_id=p_profile AND version_id=p_version;
 INSERT INTO private.crm_board_acl_stage_operations(board_id,profile_id,version_id,stage_id,operation,scope,allowed)
 SELECT p_board,p_profile,p_version,(x->>'stage_id')::uuid,x->>'operation',x->>'scope',(x->>'allowed')::boolean FROM jsonb_array_elements(p_stage_rules) x;
 INSERT INTO private.crm_board_acl_fields(board_id,profile_id,version_id,stage_id,field_key,access)
 SELECT p_board,p_profile,p_version,(x->>'stage_id')::uuid,x->>'field_key',x->>'access' FROM jsonb_array_elements(p_fields) x;
 INSERT INTO private.crm_board_acl_transitions(board_id,profile_id,version_id,from_stage_id,to_stage_id,allowed)
 SELECT p_board,p_profile,p_version,(x->>'from_stage_id')::uuid,(x->>'to_stage_id')::uuid,(x->>'allowed')::boolean FROM jsonb_array_elements(p_transitions) x;
 INSERT INTO private.crm_board_acl_configured_versions(board_id,profile_id,version_id)
 VALUES(p_board,p_profile,p_version) ON CONFLICT DO NOTHING;
 v_revision:=private.e1_admin_record(v_actor,'crm.board_acl.version.save',p_board::text||':'||p_profile::text||':'||p_version::text,v_previous,private.crm_acl_version_rules(p_board,p_profile,p_version));
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$$;

REVOKE ALL ON FUNCTION public.local_crm_board_acl_detail_save(text,bigint,uuid,uuid,uuid,jsonb,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_board_acl_detail_save(text,bigint,uuid,uuid,uuid,jsonb,jsonb,jsonb) TO service_role;

CREATE OR REPLACE FUNCTION private.crm_acl_actor_active(p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN public.app_users u ON u.id=p.id WHERE p.id=p_user AND p.active AND NOT u.locked_permanently
 AND (u.locked_until IS NULL OR u.locked_until<=now()));
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_owner(p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_acl_actor_active(p_user) AND EXISTS(
 SELECT 1 FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id
 WHERE a.singleton AND a.owner_id=p_user AND p.role='superuser');
$$;

-- An inactive member grants nothing. An inactive template contributes no inherited rules.
CREATE OR REPLACE FUNCTION private.crm_acl_member_context(p_board uuid,p_user uuid)
RETURNS TABLE(member_id uuid,template_id uuid) LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT m.id,t.id FROM private.crm_board_acl_profiles m
 JOIN private.crm_boards b ON b.id=m.board_id AND b.active
 JOIN public.profiles p ON p.id=m.employee_id JOIN public.app_roles r ON r.slug=p.role AND NOT r.is_system
 LEFT JOIN private.crm_board_acl_profiles t ON t.board_id=m.board_id AND t.id=m.template_id AND t.kind='template' AND t.active
 WHERE m.board_id=p_board AND m.employee_id=p_user AND m.kind='member' AND m.active AND private.crm_acl_actor_active(p_user);
$$;

-- Resolve the SAME operation/scope: personal stage > personal board > template stage > template board.
-- NULL means no rule. Across matching scopes, explicit denial wins; otherwise at least one allow is needed.
CREATE OR REPLACE FUNCTION private.crm_acl_effective_rule(p_board uuid,p_user uuid,p_key text,p_scope text,p_version uuid,p_stage uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce(
 (SELECT o.allowed FROM private.crm_board_acl_stage_operations o WHERE o.board_id=p_board AND o.profile_id=c.member_id AND o.version_id=p_version AND o.stage_id=p_stage AND o.operation=p_key AND o.scope=p_scope),
 (SELECT o.allowed FROM private.crm_board_acl_operations o WHERE o.board_id=p_board AND o.profile_id=c.member_id AND o.operation=p_key AND o.scope=p_scope),
 (SELECT o.allowed FROM private.crm_board_acl_stage_operations o WHERE o.board_id=p_board AND o.profile_id=c.template_id AND o.version_id=p_version AND o.stage_id=p_stage AND o.operation=p_key AND o.scope=p_scope),
 (SELECT o.allowed FROM private.crm_board_acl_operations o WHERE o.board_id=p_board AND o.profile_id=c.template_id AND o.operation=p_key AND o.scope=p_scope)
 ) FROM private.crm_acl_member_context(p_board,p_user) c;
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_board_visible_for_user(p_board uuid,p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board)
 AND (private.crm_acl_owner(p_user) OR coalesce(private.crm_acl_effective_rule(p_board,p_user,'board.view','all',NULL,NULL),false));
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_version_configured(p_board uuid,p_user uuid,p_version uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_acl_member_context(p_board,p_user) c
 JOIN private.crm_board_acl_configured_versions v ON v.board_id=p_board AND v.profile_id IN (c.member_id,c.template_id) AND v.version_id=p_version);
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_scope_allowed(p_board uuid,p_user uuid,p_key text,p_version uuid,p_stage uuid,p_scopes text[])
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce(
 p_key=ANY(private.crm_board_acl_operation_keys()) AND p_key<>'board.view'
 AND private.crm_acl_board_visible_for_user(p_board,p_user)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id=p_stage)
 AND (private.crm_acl_owner(p_user) OR (
 private.crm_acl_version_configured(p_board,p_user,p_version)
 AND (SELECT coalesce(bool_or(v.allowed),false) AND NOT coalesce(bool_or(v.allowed IS FALSE),false)
 FROM unnest(p_scopes) s(scope)
 CROSS JOIN LATERAL (SELECT private.crm_acl_effective_rule(p_board,p_user,p_key,s.scope,p_version,p_stage) AS allowed) v)
 )),false);
$$;

-- Derive matching scopes from the authenticated actor and persisted request context, never client flags.
CREATE OR REPLACE FUNCTION private.crm_acl_context_scopes(p_user uuid,p_department uuid,p_team uuid,p_created boolean,p_assigned boolean)
RETURNS text[] LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT array_remove(ARRAY['all',
 CASE WHEN p_created THEN 'created' END,
 CASE WHEN p_assigned THEN 'assigned' END,
 CASE WHEN EXISTS(SELECT 1 FROM private.e1_team_members m JOIN private.e1_teams t ON t.id=m.team_id AND t.active
 JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE m.user_id=p_user AND m.team_id=p_team AND t.department_id=p_department AND m.active) THEN 'team' END,
 CASE WHEN EXISTS(SELECT 1 FROM private.e1_department_members m JOIN private.e1_departments d ON d.id=m.department_id AND d.active
 WHERE m.user_id=p_user AND m.department_id=p_department AND m.active) THEN 'department' END],NULL);
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_request_allowed_on_board(p_user uuid,p_key text,p_request uuid,p_board uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q
 CROSS JOIN LATERAL (SELECT private.crm_acl_context_scopes(p_user,q.department_id,q.team_id,q.created_by=p_user,
 EXISTS(SELECT 1 FROM private.crm_request_participants x WHERE x.request_id=q.id AND x.user_id=p_user)) AS scopes) c
 WHERE q.id=p_request AND p_key=ANY(private.crm_board_acl_operation_keys()) AND p_key NOT IN ('board.view','tasks.create')
 AND private.crm_acl_scope_allowed(p_board,p_user,'tasks.view_details',q.version_id,q.stage_id,c.scopes)
 AND private.crm_acl_scope_allowed(p_board,p_user,p_key,q.version_id,q.stage_id,c.scopes));
$$;
-- Primary board is authoritative. When a secondary board is supplied it may only narrow authority.
CREATE OR REPLACE FUNCTION private.crm_acl_request_allowed(p_user uuid,p_key text,p_request uuid,p_board uuid DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
 WHERE q.id=p_request AND p_key=ANY(private.crm_board_acl_operation_keys()) AND p_key NOT IN ('board.view','tasks.create')
 AND (private.crm_acl_owner(p_user) OR (pb.board_id IS NOT NULL AND private.crm_acl_request_allowed_on_board(p_user,p_key,q.id,pb.board_id)
 AND (p_board IS NULL OR p_board=pb.board_id OR private.crm_acl_request_allowed_on_board(p_user,p_key,q.id,p_board)))));
$$;

-- Prospective checks use only the current published version and its initial stage.
-- Creation via a secondary board also requires authority on that board.
CREATE OR REPLACE FUNCTION private.crm_acl_prospective_allowed(p_user uuid,p_key text,p_process uuid,p_department uuid,p_team uuid,p_board uuid DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.e1_processes p
 JOIN LATERAL (SELECT id FROM private.crm_process_versions WHERE process_id=p.id AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1) v ON true
 JOIN private.crm_process_stages s ON s.version_id=v.id AND s.is_initial
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=p.id
 CROSS JOIN LATERAL (SELECT private.crm_acl_context_scopes(p_user,p_department,p_team,
 p_key<>'tasks.create' OR (p_department IS NULL AND p_team IS NULL),false) AS scopes) c
 WHERE p.id=p_process AND p.active AND p_key=ANY(private.crm_board_acl_operation_keys()) AND p_key<>'board.view'
 AND (p_department IS NULL OR EXISTS(SELECT 1 FROM private.e1_departments d WHERE d.id=p_department AND d.active))
 AND (p_team IS NULL OR EXISTS(SELECT 1 FROM private.e1_teams t WHERE t.id=p_team AND t.department_id=p_department AND t.active))
 AND (private.crm_acl_owner(p_user) OR (pb.board_id IS NOT NULL
 AND private.crm_acl_scope_allowed(pb.board_id,p_user,p_key,v.id,s.id,c.scopes)
 AND (p_board IS NULL OR p_board=pb.board_id OR private.crm_acl_scope_allowed(p_board,p_user,p_key,v.id,s.id,c.scopes)))));
$$;

-- Missing field rules are hidden. Edit also requires the stage/action permission.
CREATE OR REPLACE FUNCTION private.crm_acl_field_mode_on_board(p_user uuid,p_board uuid,p_version uuid,p_stage uuid,p_key text)
RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce((SELECT coalesce(
 (SELECT f.access FROM private.crm_board_acl_fields f WHERE f.board_id=p_board AND f.profile_id=c.member_id AND f.version_id=p_version AND f.stage_id=p_stage AND f.field_key=p_key),
 (SELECT f.access FROM private.crm_board_acl_fields f WHERE f.board_id=p_board AND f.profile_id=c.template_id AND f.version_id=p_version AND f.stage_id=p_stage AND f.field_key=p_key))
 FROM private.crm_acl_member_context(p_board,p_user) c WHERE private.crm_acl_version_configured(p_board,p_user,p_version)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id=p_stage)
 AND private.crm_acl_board_visible_for_user(p_board,p_user)), 'hidden');
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_request_field_access(p_user uuid,p_request uuid,p_key text,p_board uuid DEFAULT NULL)
RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce((SELECT CASE WHEN private.crm_acl_owner(p_user) THEN 'edit'
 WHEN NOT private.crm_acl_request_allowed(p_user,'tasks.view_details',q.id,p_board) OR f.primary_mode='hidden' OR f.secondary_mode='hidden' THEN 'hidden'
 WHEN f.primary_mode='edit' AND f.secondary_mode='edit' AND private.crm_acl_request_allowed(p_user,'requests.edit_fields',q.id,p_board) THEN 'edit'
 ELSE 'read' END
 FROM private.crm_requests q JOIN private.crm_field_definitions d ON d.version_id=q.version_id AND d.field_key=p_key
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
 CROSS JOIN LATERAL (SELECT private.crm_acl_field_mode_on_board(p_user,pb.board_id,q.version_id,q.stage_id,p_key) primary_mode,
 CASE WHEN p_board IS NULL OR p_board=pb.board_id THEN 'edit' ELSE private.crm_acl_field_mode_on_board(p_user,p_board,q.version_id,q.stage_id,p_key) END secondary_mode) f
 WHERE q.id=p_request),'hidden');
$$;

-- Explicit directed edge grant, independent of workflow completion conditions.
CREATE OR REPLACE FUNCTION private.crm_acl_edge_allowed_on_board(p_user uuid,p_board uuid,p_version uuid,p_from uuid,p_to uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce((SELECT coalesce(
 (SELECT t.allowed FROM private.crm_board_acl_transitions t WHERE t.board_id=p_board AND t.profile_id=c.member_id AND t.version_id=p_version AND t.from_stage_id=p_from AND t.to_stage_id=p_to),
 (SELECT t.allowed FROM private.crm_board_acl_transitions t WHERE t.board_id=p_board AND t.profile_id=c.template_id AND t.version_id=p_version AND t.from_stage_id=p_from AND t.to_stage_id=p_to))
 FROM private.crm_acl_member_context(p_board,p_user) c WHERE private.crm_acl_board_visible_for_user(p_board,p_user) AND private.crm_acl_version_configured(p_board,p_user,p_version)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id=p_from)
 AND EXISTS(SELECT 1 FROM private.crm_acl_mapped_stages(p_board,p_version) s WHERE s.stage_id=p_to)),false);
$$;
CREATE OR REPLACE FUNCTION private.crm_acl_request_transition_allowed(p_user uuid,p_request uuid,p_to uuid,p_board uuid DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM private.crm_requests q
 JOIN private.crm_process_transitions t ON t.version_id=q.version_id AND t.from_stage_id=q.stage_id AND t.to_stage_id=p_to
 LEFT JOIN private.crm_primary_boards pb ON pb.process_id=q.process_id
 WHERE q.id=p_request AND (private.crm_acl_owner(p_user) OR (
 private.crm_acl_request_allowed(p_user,'requests.transition',q.id,p_board)
 AND private.crm_acl_edge_allowed_on_board(p_user,pb.board_id,q.version_id,q.stage_id,p_to)
 AND (p_board IS NULL OR p_board=pb.board_id OR private.crm_acl_edge_allowed_on_board(p_user,p_board,q.version_id,q.stage_id,p_to)))));
$$;

REVOKE ALL ON FUNCTION private.crm_acl_actor_active(uuid),private.crm_acl_owner(uuid),
 private.crm_acl_member_context(uuid,uuid),private.crm_acl_effective_rule(uuid,uuid,text,text,uuid,uuid),
 private.crm_acl_board_visible_for_user(uuid,uuid),private.crm_acl_version_configured(uuid,uuid,uuid),
 private.crm_acl_scope_allowed(uuid,uuid,text,uuid,uuid,text[]),private.crm_acl_context_scopes(uuid,uuid,uuid,boolean,boolean),
 private.crm_acl_request_allowed_on_board(uuid,text,uuid,uuid),private.crm_acl_request_allowed(uuid,text,uuid,uuid),
 private.crm_acl_prospective_allowed(uuid,text,uuid,uuid,uuid,uuid),
 private.crm_acl_field_mode_on_board(uuid,uuid,uuid,uuid,text),private.crm_acl_request_field_access(uuid,uuid,text,uuid),
 private.crm_acl_edge_allowed_on_board(uuid,uuid,uuid,uuid,uuid),private.crm_acl_request_transition_allowed(uuid,uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role;
-- Do not wire these helpers until all request, field, transition, creation, board and analytics entrypoints
-- have been adapted together. Mutations must retain the existing configuration/session/request locks.
