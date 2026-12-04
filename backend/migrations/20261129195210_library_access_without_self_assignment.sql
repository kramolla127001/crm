-- A grant holder can browse/import stylist references without being the
-- task's assigned stylist, and without normal computer-upload permission.
-- Retain the active styling stage, legitimate task visibility and the custom
-- CRM session check; never expose the private Storage bucket to the browser.
CREATE OR REPLACE FUNCTION public.local_stylist_library_access(
 p_token text,p_task_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE uid uuid; t public.tasks%rowtype;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла или доступ отключён' USING ERRCODE='28000';
 END IF;
 -- The task-visibility function reads auth.uid(); use the same local
 -- request identity that public.local_gateway sets after CRM authentication.
 PERFORM set_config('request.jwt.claim.sub',uid::text,true);
 SELECT * INTO t FROM public.tasks WHERE id=p_task_id;
 IF NOT FOUND OR t.status<>'stylist'
    OR t.workflow_stage_id IS DISTINCT FROM 'styling.active'
    OR NOT private.has_permission(uid,'files.use_stylist_library')
    OR NOT private.can_view_task(p_task_id) THEN
  RAISE EXCEPTION 'Библиотека доступна при наличии разрешения и доступа к заявке на этапе «Стилизация: В работе»'
   USING ERRCODE='42501';
 END IF;
 RETURN jsonb_build_object('actor_id',uid,'task_id',p_task_id);
END
$function$;
REVOKE ALL ON FUNCTION public.local_stylist_library_access(text,uuid)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_library_access(text,uuid)
 TO service_role;

-- Attach must re-check permissions via the access RPC, and keep the stage
-- check under the row lock, but not compare stylist_id to the caller.
-- Patch only the assignment check so all existing limits, audit, source
-- verification, file checks and version creation remain unchanged.
DO $migration$
DECLARE fn text;
 old_guard text := 'IF NOT FOUND OR task_row.stylist_id IS DISTINCT FROM uid'
   || E'\n    OR task_row.status <> ''stylist''';
 new_guard text := 'IF NOT FOUND OR task_row.status <> ''stylist''';
BEGIN
 SELECT pg_get_functiondef(
  'public.local_stylist_library_attach(text,uuid,text,text,text,text)'::regprocedure
 ) INTO fn;
 IF position(old_guard IN fn)=0 THEN
  RAISE EXCEPTION 'Unexpected stylist library attach function; aborting migration';
 END IF;
 fn:=replace(fn,old_guard,new_guard);
 EXECUTE fn;
END
$migration$;

REVOKE ALL ON FUNCTION public.local_stylist_library_attach(text,uuid,text,text,text,text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_library_attach(text,uuid,text,text,text,text)
 TO service_role;
