
-- Storage-managed objects remain read-only: the catalog is reconciled via a
-- service-role-only SQL function whenever the browser reads a folder.
CREATE TABLE IF NOT EXISTS public.stylist_library_files (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  storage_object_id uuid NOT NULL UNIQUE,
  storage_path text NOT NULL UNIQUE,
  folder_path text NOT NULL DEFAULT '',
  original_filename text NOT NULL
    CHECK (char_length(original_filename) BETWEEN 1 AND 200
      AND position('/' IN original_filename)=0
      AND position(chr(92) IN original_filename)=0
      AND original_filename !~ '[[:cntrl:]]'),
  mime_type text,
  size_bytes bigint NOT NULL DEFAULT 0 CHECK (size_bytes>=0),
  description text,
  tags text[] NOT NULL DEFAULT ARRAY[]::text[],
  registered_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  storage_updated_at timestamptz
);
CREATE INDEX IF NOT EXISTS stylist_library_files_folder_name_idx
 ON public.stylist_library_files (folder_path, original_filename, id);
CREATE INDEX IF NOT EXISTS stylist_library_files_tags_idx
 ON public.stylist_library_files USING gin (tags);
ALTER TABLE public.stylist_library_files ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stylist_library_files FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.stylist_library_files TO service_role;

-- Backfill all existing source objects, leaving their stored keys untouched.
INSERT INTO public.stylist_library_files
 (storage_object_id,storage_path,folder_path,original_filename,mime_type,size_bytes,storage_updated_at)
SELECT o.id,o.name,
 CASE WHEN strpos(o.name,'/')>0 THEN regexp_replace(o.name,'/[^/]*$','') ELSE '' END,
 regexp_replace(o.name,'^.*/',''),o.metadata->>'mimetype',
 COALESCE((o.metadata->>'size')::bigint,0),o.updated_at
FROM storage.objects o
WHERE o.bucket_id='stylist-library'
 AND o.archived_at IS NULL
 AND NOT COALESCE(o.is_delete_marker,false)
ON CONFLICT (storage_path) DO NOTHING;

-- No triggers or writes on Supabase-managed storage tables.
-- Reconcile exactly one folder against actual Storage metadata, keeping
-- human-edited Russian names, descriptions and tags intact.
CREATE OR REPLACE FUNCTION public.local_stylist_library_sync(p_folder text DEFAULT '')
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $catalog$
DECLARE changed integer:=0; num integer;
BEGIN
 IF p_folder IS NULL OR char_length(p_folder)>500
    OR left(p_folder,1)='/' OR right(p_folder,1)='/'
    OR position(chr(92) IN p_folder)>0
    OR p_folder ~ '(^|/)\.{1,2}(/|$)' OR p_folder ~ '[[:cntrl:]]' THEN
  RAISE EXCEPTION 'Недопустимый путь папки' USING ERRCODE='22023';
 END IF;
 -- Preserve display names when the same Storage object moves/renames.
 UPDATE public.stylist_library_files c
 SET storage_path=o.name,
     folder_path=CASE WHEN strpos(o.name,'/')>0 THEN regexp_replace(o.name,'/[^/]*$','') ELSE '' END,
     mime_type=o.metadata->>'mimetype',
     size_bytes=COALESCE((o.metadata->>'size')::bigint,0),
     storage_updated_at=o.updated_at,
     updated_at=now()
 FROM storage.objects o
 WHERE o.bucket_id='stylist-library'
   AND o.archived_at IS NULL AND NOT COALESCE(o.is_delete_marker,false)
   AND (CASE WHEN strpos(o.name,'/')>0 THEN regexp_replace(o.name,'/[^/]*$','') ELSE '' END)=p_folder
   AND c.storage_object_id=o.id AND c.storage_path IS DISTINCT FROM o.name;
 GET DIAGNOSTICS num=ROW_COUNT; changed:=changed+num;

 INSERT INTO public.stylist_library_files
  (storage_object_id,storage_path,folder_path,original_filename,mime_type,size_bytes,storage_updated_at)
 SELECT o.id,o.name,p_folder,regexp_replace(o.name,'^.*/',''),
        o.metadata->>'mimetype',COALESCE((o.metadata->>'size')::bigint,0),o.updated_at
 FROM storage.objects o
 WHERE o.bucket_id='stylist-library'
   AND o.archived_at IS NULL AND NOT COALESCE(o.is_delete_marker,false)
   AND (CASE WHEN strpos(o.name,'/')>0 THEN regexp_replace(o.name,'/[^/]*$','') ELSE '' END)=p_folder
 ON CONFLICT (storage_path) DO UPDATE
 SET storage_object_id=EXCLUDED.storage_object_id,
     folder_path=EXCLUDED.folder_path,
     mime_type=EXCLUDED.mime_type,
     size_bytes=EXCLUDED.size_bytes,
     storage_updated_at=EXCLUDED.storage_updated_at,
     updated_at=now()
 WHERE (public.stylist_library_files.storage_object_id,
        public.stylist_library_files.folder_path,
        public.stylist_library_files.mime_type,
        public.stylist_library_files.size_bytes,
        public.stylist_library_files.storage_updated_at)
   IS DISTINCT FROM
       (EXCLUDED.storage_object_id,EXCLUDED.folder_path,
        EXCLUDED.mime_type,EXCLUDED.size_bytes,EXCLUDED.storage_updated_at);
 GET DIAGNOSTICS num=ROW_COUNT; changed:=changed+num;

 DELETE FROM public.stylist_library_files c
 WHERE c.folder_path=p_folder AND NOT EXISTS(
  SELECT 1 FROM storage.objects o
  WHERE o.bucket_id='stylist-library'
    AND o.name=c.storage_path AND o.id=c.storage_object_id
    AND o.archived_at IS NULL AND NOT COALESCE(o.is_delete_marker,false)
 );
 GET DIAGNOSTICS num=ROW_COUNT; changed:=changed+num;
 RETURN changed;
END
$catalog$;
REVOKE ALL ON FUNCTION public.local_stylist_library_sync(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_library_sync(text) TO service_role;

-- The original filename is always sourced from the catalog, not the browser.
CREATE OR REPLACE FUNCTION public.local_stylist_library_attach(p_token text, p_task_id uuid, p_source text, p_target text, p_filename text, p_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid; task_row public.tasks%rowtype; slot_id uuid;
 slot_number integer; version_id uuid; src storage.objects%rowtype;
 copied storage.objects%rowtype; ext text; stored_mime text;
 catalog_filename text;
BEGIN
 uid:=(public.local_stylist_library_access(p_token,p_task_id)->>'actor_id')::uuid;
 SELECT * INTO task_row FROM public.tasks WHERE id=p_task_id FOR UPDATE;
 IF NOT FOUND OR task_row.status <> 'stylist'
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
 SELECT c.original_filename INTO catalog_filename
 FROM public.stylist_library_files c
 WHERE c.storage_path=p_source AND c.storage_object_id=src.id;
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Файл отсутствует в каталоге библиотеки' USING ERRCODE='22023';
 END IF;
 IF p_filename IS DISTINCT FROM catalog_filename THEN
  RAISE EXCEPTION 'Название исходного файла изменилось. Обновите библиотеку' USING ERRCODE='40901';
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
 VALUES(slot_id,1,p_target,catalog_filename,stored_mime,uid)
 RETURNING id INTO version_id;
 UPDATE public.asset_slots SET current_version_id=version_id WHERE id=slot_id;
 INSERT INTO public.task_events(task_id,actor_id,action,details)
 VALUES(p_task_id,uid,'asset_version',
 jsonb_build_object('slot_id',slot_id,'kind','stylist_reference','version',1,
                    'source','stylist_library'));
 RETURN jsonb_build_object('slot_id',slot_id,'version_id',version_id,'ok',true);
END $function$

