-- Preview: owner-bound administration of global overrides and board-local ACL profiles.
-- Board ACLs are configuration only until the request/transition evaluator is switched.
CREATE OR REPLACE FUNCTION public.local_crm_global_override_get(p_token text,p_user uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_revision bigint; v_owner uuid; v_role text; v_active boolean;
BEGIN
 SELECT revision,owner_id INTO STRICT v_revision,v_owner FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 SELECT p.role,p.active INTO v_role,v_active FROM public.profiles p WHERE p.id=p_user;
 IF NOT FOUND OR p_user=v_owner OR v_role='superuser' THEN
  RAISE EXCEPTION 'Protected or unknown employee' USING ERRCODE='42501';
 END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,'active',v_active,
 'operations',coalesce((SELECT jsonb_agg(jsonb_build_object('key',k.key,'label',k.label,'group',k.group_name,
 'inherited',EXISTS(SELECT 1 FROM public.app_role_permissions g WHERE g.role_slug=v_role AND g.permission_key=k.key),
 'override',(SELECT o.allowed FROM private.crm_global_permission_overrides o WHERE o.user_id=p_user AND o.permission_key=k.key),
 'effective',private.crm_global_allowed(p_user,k.key)) ORDER BY k.group_name,k.label,k.key)
 FROM public.app_permissions k WHERE k.key=ANY(private.crm_global_permission_keys())),'[]'::jsonb));
END;
$$;
CREATE OR REPLACE FUNCTION public.local_crm_global_override_set(p_token text,p_expected_revision bigint,p_user uuid,p_key text,p_allowed boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid; v_old boolean; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_user IS NULL OR p_user=v_actor OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=p_user AND p.role<>'superuser' FOR UPDATE) THEN
  RAISE EXCEPTION 'Protected or unknown employee' USING ERRCODE='42501';
 END IF;
 IF p_key IS NULL OR NOT(p_key=ANY(private.crm_global_permission_keys())) THEN
  RAISE EXCEPTION 'Unknown global permission' USING ERRCODE='22023';
 END IF;
 SELECT allowed INTO v_old FROM private.crm_global_permission_overrides WHERE user_id=p_user AND permission_key=p_key;
 IF p_allowed IS NULL THEN
  DELETE FROM private.crm_global_permission_overrides WHERE user_id=p_user AND permission_key=p_key;
 ELSE
  INSERT INTO private.crm_global_permission_overrides(user_id,permission_key,allowed) VALUES(p_user,p_key,p_allowed)
   ON CONFLICT(user_id,permission_key) DO UPDATE SET allowed=excluded.allowed;
 END IF;
 v_revision:=private.e1_admin_record(v_actor,'crm.global_override.set',p_user::text||':'||p_key,jsonb_build_object('allowed',v_old),jsonb_build_object('allowed',p_allowed));
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$$;
CREATE OR REPLACE FUNCTION private.crm_board_acl_operation_keys()
RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT ARRAY['board.view','tasks.create','tasks.view_details','tasks.edit_description','tasks.assign','requests.edit_fields',
 'requests.transition','requests.approve_transition','history.view','requests.wip_audit_view','requests.wip_override']::text[];
$$;
REVOKE ALL ON FUNCTION private.crm_board_acl_operation_keys() FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_board_acl_get(p_token text,p_board uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_revision bigint; v_owner uuid;
BEGIN
 SELECT revision,owner_id INTO STRICT v_revision,v_owner FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board) THEN RAISE EXCEPTION 'Unknown board' USING ERRCODE='22023'; END IF;
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'employees',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',p.full_name,'active',p.active,'role',p.role) ORDER BY p.full_name,p.id) FROM public.profiles p WHERE p.id<>v_owner AND p.role<>'superuser'),'[]'::jsonb),
 'operations',coalesce((SELECT jsonb_agg(jsonb_build_object('key',k.key,'label',CASE WHEN k.key='board.view' THEN 'Просмотр доски' ELSE coalesce(a.label,k.key) END,
 'scopes',CASE WHEN k.key='board.view' THEN '["all"]'::jsonb WHEN k.key='tasks.create' THEN '["all","created","team","department"]'::jsonb ELSE '["all","created","assigned","team","department"]'::jsonb END) ORDER BY k.ord)
 FROM unnest(private.crm_board_acl_operation_keys()) WITH ORDINALITY AS k(key,ord) LEFT JOIN public.app_permissions a ON a.key=k.key),'[]'::jsonb),
 'profiles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'kind',p.kind,'name',p.name,'employee_id',p.employee_id,'template_id',p.template_id,'active',p.active,
 'rules',coalesce((SELECT jsonb_agg(jsonb_build_object('operation',o.operation,'scope',o.scope,'allowed',o.allowed) ORDER BY o.operation,o.scope)
 FROM private.crm_board_acl_operations o WHERE o.board_id=p.board_id AND o.profile_id=p.id),'[]'::jsonb))
 ORDER BY p.kind,p.name,p.employee_id,p.id) FROM private.crm_board_acl_profiles p WHERE p.board_id=p_board),'[]'::jsonb));
END;
$$;
CREATE OR REPLACE FUNCTION public.local_crm_board_acl_profile_save(p_token text,p_expected_revision bigint,p_board uuid,p_profile uuid,p_kind text,p_name text,p_employee uuid,p_template uuid,p_active boolean,p_rules jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid; v_id uuid; v_old jsonb; v_revision bigint; v_existing private.crm_board_acl_profiles%ROWTYPE;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board FOR UPDATE) THEN RAISE EXCEPTION 'Unknown board' USING ERRCODE='22023'; END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('template','member') OR p_active IS NULL OR p_rules IS NULL OR jsonb_typeof(p_rules)<>'array' THEN RAISE EXCEPTION 'Invalid ACL profile' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_rules)>55 THEN RAISE EXCEPTION 'Rule limit' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_rules) x WHERE jsonb_typeof(x)<>'object'
  OR NOT(x ?& ARRAY['operation','scope','allowed']) OR jsonb_typeof(x->'operation')<>'string' OR jsonb_typeof(x->'scope')<>'string' OR jsonb_typeof(x->'allowed')<>'boolean'
  OR NOT((x->>'operation')=ANY(private.crm_board_acl_operation_keys()))
  OR x->>'scope' NOT IN ('all','created','assigned','team','department')
  OR (x->>'operation'='board.view' AND x->>'scope'<>'all') OR (x->>'operation'='tasks.create' AND x->>'scope'='assigned'))
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_rules) x GROUP BY x->>'operation',x->>'scope' HAVING count(*)>1)
 THEN RAISE EXCEPTION 'Invalid or duplicate board rule' USING ERRCODE='22023'; END IF;
 IF p_kind='template' THEN
  IF p_employee IS NOT NULL OR p_template IS NOT NULL OR p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'Invalid template' USING ERRCODE='22023'; END IF;
 ELSE
  IF p_name IS NOT NULL OR p_employee IS NULL OR p_employee=v_actor OR NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=p_employee AND p.role<>'superuser') THEN RAISE EXCEPTION 'Protected or unknown employee' USING ERRCODE='42501'; END IF;
  IF p_template IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.crm_board_acl_profiles p WHERE p.board_id=p_board AND p.id=p_template AND p.kind='template') THEN RAISE EXCEPTION 'Unknown board template' USING ERRCODE='22023'; END IF;
 END IF;
 IF p_profile IS NOT NULL THEN
  SELECT * INTO v_existing FROM private.crm_board_acl_profiles WHERE board_id=p_board AND id=p_profile FOR UPDATE;
  IF NOT FOUND OR v_existing.kind<>p_kind OR v_existing.employee_id IS DISTINCT FROM p_employee THEN RAISE EXCEPTION 'Profile identity cannot change' USING ERRCODE='22023'; END IF;
  v_id:=p_profile;
  v_old:=jsonb_build_object('profile',to_jsonb(v_existing),'rules',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.operation,o.scope) FROM private.crm_board_acl_operations o WHERE o.board_id=p_board AND o.profile_id=v_id),'[]'::jsonb));
  UPDATE private.crm_board_acl_profiles SET name=CASE WHEN p_kind='template' THEN btrim(p_name) ELSE NULL END,template_id=p_template,active=p_active WHERE board_id=p_board AND id=v_id;
 ELSE
  INSERT INTO private.crm_board_acl_profiles(board_id,kind,name,employee_id,template_id,active)
  VALUES(p_board,p_kind,CASE WHEN p_kind='template' THEN btrim(p_name) ELSE NULL END,p_employee,p_template,p_active) RETURNING id INTO v_id;
  v_old:='{}'::jsonb;
 END IF;
 DELETE FROM private.crm_board_acl_operations WHERE board_id=p_board AND profile_id=v_id;
 INSERT INTO private.crm_board_acl_operations(board_id,profile_id,operation,scope,allowed)
 SELECT p_board,v_id,x->>'operation',x->>'scope',(x->>'allowed')::boolean FROM jsonb_array_elements(p_rules) x;
 v_revision:=private.e1_admin_record(v_actor,'crm.board_acl.profile.save',p_board::text||':'||v_id::text,v_old,
 jsonb_build_object('kind',p_kind,'name',p_name,'employee_id',p_employee,'template_id',p_template,'active',p_active,'rules',p_rules));
 RETURN jsonb_build_object('id',v_id,'configuration_revision',v_revision::text);
END;
$$;
REVOKE ALL ON FUNCTION public.local_crm_global_override_get(text,uuid),public.local_crm_global_override_set(text,bigint,uuid,text,boolean),
 public.local_crm_board_acl_get(text,uuid),public.local_crm_board_acl_profile_save(text,bigint,uuid,uuid,text,text,uuid,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_global_override_get(text,uuid),public.local_crm_global_override_set(text,bigint,uuid,text,boolean),
 public.local_crm_board_acl_get(text,uuid),public.local_crm_board_acl_profile_save(text,bigint,uuid,uuid,text,text,uuid,uuid,boolean,jsonb) TO service_role;
