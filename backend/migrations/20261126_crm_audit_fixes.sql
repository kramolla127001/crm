-- Applied production migration: crm_audit_fixes_20261126.
-- Global target-login throttling reuses auth_login_events.login_key and
-- auth_rate_buckets.key_digest; no extra columns are needed. The Edge gateway
-- now uses HMAC(target normalized login) rather than HMAC(source + login).
-- Keep this migration as the applied schema archive; do not rerun it.

DO $$
DECLARE old_sql text :=
 'from (select * from public.tasks t where private.can_view_task(t.id) order by t.number desc limit 2000) t';
 new_sql text :=
 'from (select * from public.tasks t where private.can_view_task(t.id) and (nullif(p_data->>''before_number'','''') is null or t.number < (p_data->>''before_number'')::bigint) order by t.number desc limit 250) t';
 definition text;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO definition;
 IF position(old_sql in definition)=0 THEN
   RAISE EXCEPTION 'Unexpected tasks query in local_gateway; migration not applied';
 END IF;
 EXECUTE replace(definition,old_sql,new_sql);
END $$;

CREATE OR REPLACE FUNCTION public.local_select_asset_version(p_token text, p_task_id uuid, p_slot_id uuid, p_version_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; t public.tasks%rowtype; s public.asset_slots%rowtype;
 v public.asset_versions%rowtype;
BEGIN
 actor := private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);
 SELECT * INTO t FROM public.tasks WHERE id=p_task_id FOR UPDATE;
 IF NOT FOUND OR NOT private.can_view_task(p_task_id) THEN
   RAISE EXCEPTION 'Заявка недоступна' USING errcode='42501';
 END IF;
 IF EXISTS(SELECT 1 FROM private.task_delete_requests WHERE task_id=p_task_id) THEN
   RAISE EXCEPTION 'Заявка удаляется' USING errcode='40001';
 END IF;
 SELECT * INTO s FROM public.asset_slots WHERE id=p_slot_id AND task_id=p_task_id FOR UPDATE;
 IF NOT FOUND OR s.removed_at IS NOT NULL OR s.purge_token IS NOT NULL THEN
   RAISE EXCEPTION 'Фотография недоступна' USING errcode='22023';
 END IF;
 IF NOT (
   (s.kind='ai' AND t.status='rework' AND
    private.has_permission(actor,'files.upload_ai') AND
    (t.creator_id=actor OR private.has_permission(actor,'workflow.override')))
   OR
   (s.kind='design' AND t.status='design_rework' AND
    private.has_permission(actor,'files.upload_design') AND
    (t.designer_id=actor OR private.has_permission(actor,'workflow.override')))
 ) OR s.review_state NOT IN ('pending','rejected') THEN
   RAISE EXCEPTION 'Выбор версии разрешён только при доработке фотографий' USING errcode='42501';
 END IF;
 SELECT * INTO v FROM public.asset_versions
   WHERE id=p_version_id AND slot_id=s.id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Версия не найдена' USING errcode='22023'; END IF;
 IF v.file_purged_at IS NOT NULL THEN
   RAISE EXCEPTION 'Файл версии уже удалён по сроку хранения' USING errcode='22023';
 END IF;
 IF v.file_purge_claimed_at IS NOT NULL THEN
   RAISE EXCEPTION 'Версия сейчас очищается. Обновите карточку.' USING errcode='40001';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM storage.objects o
   WHERE o.bucket_id='task-assets' AND o.name=v.storage_path) THEN
   RAISE EXCEPTION 'Файл версии отсутствует в хранилище' USING errcode='22023';
 END IF;
 IF s.current_version_id IS DISTINCT FROM v.id THEN
   UPDATE public.asset_slots SET current_version_id=v.id,review_state='pending' WHERE id=s.id;
   INSERT INTO public.task_events(task_id,actor_id,action,details)
   VALUES(p_task_id,actor,'asset_version',
    jsonb_build_object('slot_id',s.id,'kind',s.kind,'version',v.version_number,'mode','reselect'));
 END IF;
 RETURN jsonb_build_object('slot_id',s.id,'version_id',v.id,
   'version_number',v.version_number,'storage_path',v.storage_path);
END $function$;
REVOKE ALL ON FUNCTION public.local_select_asset_version(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_select_asset_version(text,uuid,uuid,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.local_comment_photo_cleanup_paths(p_token text, p_paths text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; allowed jsonb;
BEGIN
 actor := private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 IF coalesce(array_length(p_paths,1),0)>15 THEN
   RAISE EXCEPTION 'Слишком много файлов' USING errcode='22023';
 END IF;
 SELECT coalesce(jsonb_agg(path),'[]'::jsonb) INTO allowed
 FROM unnest(p_paths) AS candidate(path)
 WHERE path ~ '^[0-9a-f-]{36}/comments-[0-9a-f-]{36}/[0-9a-f-]{36}[.](jpg|png|webp|gif)$'
   AND split_part(path,'/',2)='comments-'||actor::text
   AND NOT EXISTS (SELECT 1 FROM public.task_stage_comment_photos attached
                   WHERE attached.storage_path=path);
 RETURN allowed;
END $function$;
REVOKE ALL ON FUNCTION public.local_comment_photo_cleanup_paths(text,text[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_comment_photo_cleanup_paths(text,text[]) TO service_role;

CREATE OR REPLACE FUNCTION public.local_kanban_cover_paths(p_token text, p_task_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid; result jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 IF coalesce(array_length(p_task_ids,1),0)>100 THEN
   RAISE EXCEPTION 'Слишком много заявок' USING errcode='22023';
 END IF;
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);
 SELECT coalesce(jsonb_agg(jsonb_build_object('task_id',picked.task_id,'path',picked.storage_path)),'[]'::jsonb)
 INTO result
 FROM (
   SELECT DISTINCT ON (t.id) t.id AS task_id,v.storage_path
   FROM public.tasks t
   JOIN public.asset_slots s ON s.task_id=t.id AND s.removed_at IS NULL
   JOIN public.asset_versions v ON v.id=s.current_version_id
   WHERE t.id=ANY(p_task_ids)
     AND private.can_view_task(t.id)
     AND private.can_view_slot(s.id)
     AND private.can_read_asset(v.storage_path)
     AND v.file_purged_at IS NULL
     AND v.mime_type LIKE 'image/%'
   ORDER BY t.id,
     CASE
       WHEN s.kind=(CASE t.status
         WHEN 'to_do' THEN 'manager_reference'
         WHEN 'stylist' THEN 'stylist_reference'
         WHEN 'in_progress' THEN 'ai'
         WHEN 'rework' THEN 'ai'
         WHEN 'review' THEN 'ai'
         WHEN 'testing' THEN 'test_screenshot'
         WHEN 'design' THEN 'design'
         WHEN 'design_review' THEN 'design'
         WHEN 'design_rework' THEN 'design'
         ELSE NULL END) THEN -1
       WHEN s.kind='design' THEN 0
       WHEN s.kind='test_screenshot' THEN 1
       WHEN s.kind='ai' THEN 2
       WHEN s.kind='stylist_reference' THEN 3
       WHEN s.kind='manager_reference' THEN 4
       ELSE 99 END,
     s.slot_number,s.id
 ) picked;
 RETURN result;
END $function$;
REVOKE ALL ON FUNCTION public.local_kanban_cover_paths(text,uuid[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_kanban_cover_paths(text,uuid[]) TO service_role;

