-- A private shared reference library for assigned stylists.
-- Files are managed by administrators in Supabase Storage and are never
-- exposed directly through public buckets or browser credentials.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('stylist-library','stylist-library',false,15728640,
 ARRAY['image/jpeg','image/png','image/webp','image/gif'])
ON CONFLICT (id) DO NOTHING;

-- The CRM uses its own app_users sessions, not Supabase Auth. Both public RPCs
-- are service-role only; the Edge gateway must supply the current CRM token.
CREATE OR REPLACE FUNCTION public.local_stylist_library_access(
 p_token text,p_task_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE uid uuid; t public.tasks%rowtype; role_name text;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла или доступ отключён' USING ERRCODE='28000';
 END IF;
 SELECT p.role INTO role_name FROM public.profiles p WHERE p.id=uid AND p.active;
 SELECT * INTO t FROM public.tasks WHERE id=p_task_id;
 IF NOT FOUND OR role_name IS DISTINCT FROM 'stylist'
    OR t.stylist_id IS DISTINCT FROM uid OR t.status<>'stylist'
    OR t.workflow_stage_id IS DISTINCT FROM 'styling.active'
    OR NOT private.has_permission(uid,'files.upload_stylist') THEN
  RAISE EXCEPTION 'Библиотека доступна назначенному стилисту только на этапе «В работе»'
   USING ERRCODE='42501';
 END IF;
 RETURN jsonb_build_object('actor_id',uid,'task_id',p_task_id);
END $$;
REVOKE ALL ON FUNCTION public.local_stylist_library_access(text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_library_access(text,uuid) TO service_role;

-- A copy is first placed in task-assets with a server-generated path.
-- The DB atomically records the slot/version after validating this copy,
-- current permission, route, gallery cap and source file metadata.
CREATE OR REPLACE FUNCTION public.local_stylist_library_attach(
 p_token text,p_task_id uuid,p_source text,p_target text,p_filename text,p_mime text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE uid uuid; task_row public.tasks%rowtype; slot_id uuid;
 slot_number integer; version_id uuid; src storage.objects%rowtype;
 copied storage.objects%rowtype; ext text; stored_mime text;
BEGIN
 uid:=(public.local_stylist_library_access(p_token,p_task_id)->>'actor_id')::uuid;
 SELECT * INTO task_row FROM public.tasks WHERE id=p_task_id FOR UPDATE;
 IF NOT FOUND OR task_row.stylist_id IS DISTINCT FROM uid
    OR task_row.status <> 'stylist'
    OR task_row.workflow_stage_id IS DISTINCT FROM 'styling.active' THEN
  RAISE EXCEPTION 'Рабочий этап стилиста изменился' USING ERRCODE='40901';
 END IF;
 IF coalesce(length(p_source),0) NOT BETWEEN 5 AND 500
    OR left(p_source,1)='/' OR right(p_source,1)='/'
    OR p_source ~ '(^|/)\.{1,2}(/|$)' OR position(chr(92) IN p_source)>0
    OR p_source ~ '[[:cntrl:]]'
    OR coalesce(length(p_filename),0) NOT BETWEEN 1 AND 200
    OR p_filename ~ '[[:cntrl:]]' THEN
  RAISE EXCEPTION 'Некорректный файл библиотеки' USING ERRCODE='22023';
 END IF;
 ext:=lower(substring(p_source FROM '\.(jpe?g|png|webp|gif)$'));
 IF ext IS NULL THEN
  RAISE EXCEPTION 'Поддерживаются только изображения' USING ERRCODE='22023';
 END IF;
 stored_mime:=CASE WHEN ext IN ('jpg','jpeg') THEN 'image/jpeg'
  ELSE 'image/'||ext END;
 IF p_mime<>stored_mime THEN
  RAISE EXCEPTION 'Недопустимый формат изображения' USING ERRCODE='22023';
 END IF;
 IF p_target !~* (
  '^'||p_task_id::text||
  '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'||
  '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp|gif)$'
 ) THEN
  RAISE EXCEPTION 'Некорректный путь вложения' USING ERRCODE='22023';
 END IF;
 slot_id:=split_part(p_target,'/',2)::uuid;
 SELECT * INTO src FROM storage.objects
  WHERE bucket_id='stylist-library' AND name=p_source;
 IF NOT FOUND THEN RAISE EXCEPTION 'Изображение отсутствует в библиотеке'
  USING ERRCODE='22023'; END IF;
 IF coalesce((src.metadata->>'size')::bigint,0) NOT BETWEEN 1 AND 15728640
    OR coalesce(src.metadata->>'mimetype',stored_mime)<>stored_mime THEN
  RAISE EXCEPTION 'Файл отсутствует, повреждён или превышает 15 МБ'
   USING ERRCODE='22023';
 END IF;
 SELECT * INTO copied FROM storage.objects
  WHERE bucket_id='task-assets' AND name=p_target;
 IF NOT FOUND OR coalesce((copied.metadata->>'size')::bigint,0) NOT BETWEEN 1 AND 15728640 THEN
  RAISE EXCEPTION 'Копия фотографии ещё не сохранена' USING ERRCODE='22023';
 END IF;
 IF (SELECT count(*) FROM public.asset_slots
  WHERE task_id=p_task_id AND kind='stylist_reference'
   AND removed_at IS NULL AND purge_token IS NULL)>=20 THEN
  RAISE EXCEPTION 'Нельзя прикрепить более 20 фотографий в одну группу'
   USING ERRCODE='22023';
 END IF;
 SELECT coalesce(max(s.slot_number),0)+1 INTO slot_number
 FROM public.asset_slots s WHERE s.task_id=p_task_id AND s.kind='stylist_reference';
 INSERT INTO public.asset_slots(id,task_id,kind,slot_number,review_state)
 VALUES(slot_id,p_task_id,'stylist_reference',slot_number,'pending');
 INSERT INTO public.asset_versions(slot_id,version_number,storage_path,filename,mime_type,created_by)
 VALUES(slot_id,1,p_target,p_filename,stored_mime,uid)
 RETURNING id INTO version_id;
 UPDATE public.asset_slots SET current_version_id=version_id WHERE id=slot_id;
 INSERT INTO public.task_events(task_id,actor_id,action,details)
 VALUES(p_task_id,uid,'asset_version',
 jsonb_build_object('slot_id',slot_id,'kind','stylist_reference','version',1,
                    'source','stylist_library'));
 RETURN jsonb_build_object('slot_id',slot_id,'version_id',version_id,'ok',true);
END $$;
REVOKE ALL ON FUNCTION public.local_stylist_library_attach(text,uuid,text,text,text,text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_library_attach(text,uuid,text,text,text,text)
 TO service_role;
