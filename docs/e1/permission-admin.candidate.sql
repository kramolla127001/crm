-- E1.1 administration candidate; disposable SQL tests only.
-- Do not apply to a cloud project. Existing authorization paths unchanged.
-- No owner binding, grant, membership or organization data is seeded.
BEGIN;

-- Separate protected owner identity. Binding is a deliberate database-owner
-- bootstrap operation, not a permission assignable from the CRM interface.
CREATE TABLE private.e1_admin_state (
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 owner_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0)
);
CREATE TABLE private.e1_admin_audit (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 actor_id uuid NOT NULL,
 revision bigint NOT NULL UNIQUE,
 action text NOT NULL,
 subject text NOT NULL,
 previous jsonb NOT NULL,
 current_value jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.e1_admin_state ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_admin_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.e1_admin_state,private.e1_admin_audit FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SEQUENCE private.e1_admin_audit_id_seq FROM PUBLIC,anon,authenticated,service_role;

-- Lock the configuration revision and re-resolve the current session.
-- Preserve the existing protected superuser bootstrap while E1 is staged.
-- Do not expose this internal SECURITY INVOKER helper as an RPC.
CREATE FUNCTION private.e1_admin_guard(p_token text,p_expected_revision bigint)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE
 v_state private.e1_admin_state%ROWTYPE;
 v_actor uuid;
BEGIN
 SELECT * INTO v_state FROM private.e1_admin_state WHERE singleton FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'E1 owner not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL OR v_actor<>v_state.owner_id OR NOT EXISTS (
   SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role
   WHERE p.id=v_actor AND p.active AND r.active AND r.slug='superuser'
 ) THEN RAISE EXCEPTION 'Owner authorization required' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_state.revision THEN
   RAISE EXCEPTION 'Configuration revision conflict' USING errcode='40001';
 END IF;
 RETURN v_actor;
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_guard(text,bigint) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.e1_admin_record(p_actor uuid,p_action text,p_subject text,p_previous jsonb,p_current jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE v_revision bigint;
BEGIN
 UPDATE private.e1_admin_state SET revision=revision+1 WHERE singleton RETURNING revision INTO STRICT v_revision;
 INSERT INTO private.e1_admin_audit(actor_id,revision,action,subject,previous,current_value)
 VALUES(p_actor,v_revision,p_action,p_subject,p_previous,p_current);
 RETURN v_revision;
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_record(uuid,text,text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- First vertical slice: task capabilities plus scoped creation and transitions.
-- Empty scopes revoke the grant; process requires a nonempty explicit selection.
-- No automatic business-role creation/activation or broad/security grants.
-- Future operation registry must classify scope and protected capabilities.
CREATE FUNCTION private.e1_admin_set_task_grant(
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
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition']))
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
REVOKE ALL ON FUNCTION private.e1_admin_set_task_grant(text,bigint,text,text,text[],uuid[]) FROM PUBLIC,anon,authenticated,service_role;

-- Membership is explicit, never inferred from role or team/department relation.
-- Deactivation retains the record and history. No role/account activation here.
CREATE FUNCTION private.e1_admin_set_membership(
 p_token text,p_expected_revision bigint,p_kind text,p_unit uuid,p_user uuid,p_active boolean
) RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $e1$
DECLARE v_actor uuid; v_old boolean;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_active IS NULL OR p_user IS NULL OR p_unit IS NULL OR NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=p_user)
 THEN RAISE EXCEPTION 'Invalid membership' USING errcode='22023'; END IF;
 IF p_kind='team' THEN
  IF NOT EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id
   WHERE t.id=p_unit AND (NOT p_active OR (t.active AND d.active))) THEN RAISE EXCEPTION 'Invalid team' USING errcode='22023'; END IF;
  SELECT active INTO v_old FROM private.e1_team_members WHERE team_id=p_unit AND user_id=p_user;
  INSERT INTO private.e1_team_members(team_id,user_id,active) VALUES(p_unit,p_user,p_active)
   ON CONFLICT(team_id,user_id) DO UPDATE SET active=EXCLUDED.active;
 ELSIF p_kind='department' THEN
  IF NOT EXISTS(SELECT 1 FROM private.e1_departments WHERE id=p_unit AND (NOT p_active OR active))
   THEN RAISE EXCEPTION 'Invalid department' USING errcode='22023'; END IF;
  SELECT active INTO v_old FROM private.e1_department_members WHERE department_id=p_unit AND user_id=p_user;
  INSERT INTO private.e1_department_members(department_id,user_id,active) VALUES(p_unit,p_user,p_active)
   ON CONFLICT(department_id,user_id) DO UPDATE SET active=EXCLUDED.active;
 ELSE RAISE EXCEPTION 'Invalid membership kind' USING errcode='22023';
 END IF;
 RETURN private.e1_admin_record(v_actor,'e1.membership.set',p_kind||':'||p_unit::text||':'||p_user::text,
  jsonb_build_object('active',v_old),jsonb_build_object('active',p_active));
END;
$e1$;
REVOKE ALL ON FUNCTION private.e1_admin_set_membership(text,bigint,text,uuid,uuid,boolean) FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
