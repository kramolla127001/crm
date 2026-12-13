-- Align global and legacy permission guards with the canonical account state.
-- Preserve the bound, active owner; ordinary accounts must use canonical board ACLs.
CREATE OR REPLACE FUNCTION private.crm_global_allowed(p_user uuid,p_key text)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_acl_actor_active(p_user) AND EXISTS(
  SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
  WHERE p.id=p_user AND p.active AND p_key=ANY(private.crm_global_permission_keys())
  AND (private.crm_acl_owner(p_user) OR (NOT r.is_system AND coalesce(
    (SELECT o.allowed FROM private.crm_global_permission_overrides o WHERE o.user_id=p.id AND o.permission_key=p_key),
    EXISTS(SELECT 1 FROM public.app_role_permissions g WHERE g.role_slug=r.slug AND g.permission_key=p_key))))
 );
$$;
REVOKE ALL ON FUNCTION private.crm_global_allowed(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.has_permission(p_uid uuid,p_key text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT private.crm_acl_owner(p_uid) OR private.crm_global_allowed(p_uid,p_key);
$$;

-- Legacy tasks are not canonical requests; old role columns must never grant
-- access to their records, slots or attachments to an ordinary employee.
-- Keep existing owner behavior and function identity / ACL for policy callers.
CREATE OR REPLACE FUNCTION private.can_view_task(p_task uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT private.crm_acl_owner(auth.uid()) AND EXISTS(
  SELECT 1 FROM public.tasks t WHERE t.id=p_task);
$$;

-- The legacy gateway includes archive reads that do not call can_view_task.
-- Insert a guard at the existing authenticated dispatch boundary. Check both
-- anchors before replacement to avoid silently patching a different release.
DO $migration$
DECLARE
 v_def text := pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure);
 v_anchor text := ' -- Set a scoped identity for legacy business procedures and policies in this transaction.';
 v_wildcard text := 'case when p.role=''superuser'' then';
 v_guard text := $guard$
 -- Legacy tasks and their related assets are owner-only until canonical handlers exist.
 IF p_op IN ('manager_candidates','phase_archives','phase_archive','tasks','task','slots','versions',
  'stylist_conclusions','task_activity','task_history','task_logs','events','rejections',
  'rejections_between','test_results','design_submissions','comments','add_comment',
  'task_delete_prepare','task_delete_paths','task_delete_finalize','task_flag_set',
  'task_draft_begin','task_draft_file_prepare','task_draft_file_complete',
  'task_draft_cleanup_prepare','task_draft_cleanup_finalize','task_draft_commit',
  'task_command','asset_command','asset_remove_prepare','asset_remove_finalize','asset_allowed')
  AND NOT private.crm_acl_owner(uid) THEN
  RAISE EXCEPTION 'Legacy request operation is unavailable' USING ERRCODE='42501';
 END IF;
$guard$;
BEGIN
 IF (length(v_def)-length(replace(v_def,v_anchor,'')))/length(v_anchor)<>1
 OR (length(v_def)-length(replace(v_def,v_wildcard,'')))/length(v_wildcard)<>1
 OR strpos(v_def,'Legacy request operation is unavailable')<>0 THEN
  RAISE EXCEPTION 'Unexpected legacy gateway source; stop migration';
 END IF;
 v_def:=replace(v_def,v_anchor,v_guard||v_anchor);
 v_def:=replace(v_def,v_wildcard,'case when private.crm_acl_owner(uid) then');
 EXECUTE v_def;
END;
$migration$;
