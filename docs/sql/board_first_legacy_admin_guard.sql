-- Defense in depth for the retired account/role API.
-- Existing canonical admin RPCs, self-service password change, and owner login are unchanged.
-- No account is created, activated, reset, locked or modified by this migration.

DO $migration$
DECLARE v_def text;
 v_anchor text:=' -- Set a scoped identity for legacy business procedures and policies in this transaction.';
 v_reset text:='  if private.user_role(uid)<>''superuser'' then raise exception ''Только Superuser может сбрасывать чужие пароли''; end if;';
 v_target text:='  record_id:=(p_data->>''user_id'')::uuid;'||chr(10)||'  if length(coalesce(p_data->>''new_password'','''')) not between 10 and 256 then';
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO STRICT v_def;
 IF (length(v_def)-length(replace(v_def,v_anchor,'')))/length(v_anchor)<>1
 OR (length(v_def)-length(replace(v_def,v_reset,'')))/length(v_reset)<>1
 OR (length(v_def)-length(replace(v_def,v_target,'')))/length(v_target)<>1
 THEN RAISE EXCEPTION 'Unexpected legacy gateway source; migration stopped'; END IF;
 v_def:=replace(v_def,v_anchor,$guard$
 -- The Edge gateway already retires these operations. Never execute them via SQL fallback.
 IF p_op IN ('manage_employee','manage_role','role_category_manage','role_categories','role_grants',
  'role_audit','permissions','category_save','category_delete','staff_create','staff_update','account_security_activate')
 THEN RAISE EXCEPTION 'Retired administrative operation' USING ERRCODE='42501'; END IF;
$guard$||v_anchor);
 v_def:=replace(v_def,v_reset,$guard$
  uid:=private.crm_lock_mutation_actor(p_token);
  IF uid IS NULL OR NOT private.crm_acl_owner(uid) THEN
   RAISE EXCEPTION 'Owner authorization required' USING ERRCODE='42501';
  END IF;
$guard$);
 v_def:=replace(v_def,v_target,$guard$
  record_id:=(p_data->>'user_id')::uuid;
  -- Lock target in account/profile order. Own password changes use change_password.
  IF record_id IS NULL OR record_id=uid THEN
   RAISE EXCEPTION 'Protected or unknown employee' USING ERRCODE='42501';
  END IF;
  PERFORM 1 FROM public.app_users WHERE id=record_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown employee' USING ERRCODE='42501'; END IF;
  PERFORM 1 FROM public.profiles WHERE id=record_id AND role<>'superuser' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Protected or unknown employee' USING ERRCODE='42501'; END IF;
  if length(coalesce(p_data->>'new_password','')) not between 10 and 256 then$guard$);
 EXECUTE v_def;
END;
$migration$;

-- Retired direct RPCs are not needed by the supported gateway.
-- Do not remove SQL definitions: database migration dependencies remain intact.
REVOKE EXECUTE ON FUNCTION public.local_employee_update(text,jsonb),
 public.manage_employee(uuid,text,boolean),
 public.manage_role(text,text,text,text,text[],boolean)
 FROM PUBLIC,anon,authenticated,service_role;

-- Preserve the owner-only legacy recovery screen until coordinated UI release;
-- remove activation and role-name based access. No lock state is changed here.
CREATE OR REPLACE FUNCTION public.local_account_security(p_token text,p_action text,p_user_id uuid DEFAULT NULL::uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_revision bigint; v_snapshot jsonb; v_result jsonb;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 v_actor:=private.e1_admin_guard(p_token,v_revision);
 IF NOT private.crm_acl_owner(v_actor) THEN RAISE EXCEPTION 'Owner authorization required' USING ERRCODE='42501'; END IF;
 IF p_action='list' THEN
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('user_id',u.id,'failed_logins',u.failed_logins,
    'locked_until',u.locked_until,'permanently_locked',u.locked_permanently,
    'is_locked',u.locked_permanently OR coalesce(u.locked_until>now(),false)) ORDER BY u.full_name),'[]'::jsonb)
   FROM public.app_users u);
 ELSIF p_action='unlock' THEN
  -- Same protected, revision-checked operation as the new employee editor.
  v_snapshot:=public.local_crm_employee_security_get(p_token,p_user_id);
  v_result:=public.local_crm_employee_security_set(p_token,v_revision,p_user_id,v_snapshot->'state','unlock');
  RETURN jsonb_build_object('ok',true,'active',(v_snapshot->'state'->>'active')::boolean,
    'configuration_revision',v_result->>'configuration_revision');
 ELSE
  RAISE EXCEPTION 'Retired administrative operation' USING ERRCODE='42501';
 END IF;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_account_security(text,text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_account_security(text,text,uuid) TO service_role;
