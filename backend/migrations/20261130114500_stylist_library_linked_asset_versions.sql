-- Library-linked task images: keep one original in the private stylist-library.
-- Version storage_path remains a unique, task-scoped authorization key; it is
-- intentionally not backed by a copied task-assets object for new imports.
-- The real Storage source is library_source_path, never a client-supplied URL.
ALTER TABLE public.asset_versions
 ADD COLUMN IF NOT EXISTS library_source_path text;
COMMENT ON COLUMN public.asset_versions.library_source_path IS
 'Original key in private stylist-library; NULL for normal task-assets versions.';
CREATE INDEX IF NOT EXISTS asset_versions_library_source_path_idx
 ON public.asset_versions(library_source_path) WHERE library_source_path IS NOT NULL;

-- Preserve current role, stage, catalog, mime and image-count validation.
CREATE OR REPLACE FUNCTION public.local_stylist_library_attach(p_token text, p_task_id uuid, p_source text, p_target text, p_filename text, p_mime text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE uid uuid; task_row public.tasks%rowtype; slot_id uuid;
 slot_number integer; version_id uuid; src storage.objects%rowtype;
 ext text; stored_mime text;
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
 INSERT INTO public.asset_versions(slot_id,version_number,storage_path,filename,mime_type,created_by,library_source_path)
 VALUES(slot_id,1,p_target,catalog_filename,stored_mime,uid,p_source)
 RETURNING id INTO version_id;
 UPDATE public.asset_slots SET current_version_id=version_id WHERE id=slot_id;
 INSERT INTO public.task_events(task_id,actor_id,action,details)
 VALUES(p_task_id,uid,'asset_version',
 jsonb_build_object('slot_id',slot_id,'kind','stylist_reference','version',1,
                    'source','stylist_library','source_path',p_source));
 RETURN jsonb_build_object('slot_id',slot_id,'version_id',version_id,'ok',true);
END $function$;


-- Deleting a task photo must remove only files owned by task-assets,
-- never its shared library original. Normal database removal still applies.
CREATE OR REPLACE FUNCTION public.asset_remove_prepare(p_task_id uuid, p_slot_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 t public.tasks%rowtype;
 s public.asset_slots%rowtype;
 uid uuid:=auth.uid();
 privileged boolean;
 allowed boolean;
 current_stage boolean;
 can_purge boolean;
 removal_token uuid;
 version_count integer;
begin
 select * into t from public.tasks where id=p_task_id for update;
 if not found or not private.can_view_task(p_task_id) then
  raise exception 'Заявка недоступна' using errcode='42501';
 end if;
 select * into s from public.asset_slots where id=p_slot_id and task_id=t.id for update;
 if not found then raise exception 'Фотография не найдена' using errcode='22023'; end if;
 privileged:=private.has_permission(uid,'workflow.override');
 allowed:=(
  (s.kind='manager_reference' and private.has_permission(uid,'files.upload_manager') and (uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id) or privileged))
  or (s.kind='stylist_reference' and private.has_permission(uid,'files.upload_stylist') and (t.stylist_id=uid or privileged))
  or (s.kind='ai' and private.has_permission(uid,'files.upload_ai') and (uid=t.creator_id or privileged))
  or (s.kind='design' and private.has_permission(uid,'files.upload_design') and (t.designer_id=uid or privileged))
  or (s.kind='test_screenshot' and private.has_permission(uid,'files.upload_test') and (uid in (coalesce(t.manager_id,t.created_by),t.secondary_manager_id) or privileged))
 );
 if not allowed then raise exception 'Недостаточно прав для удаления фотографии' using errcode='42501'; end if;
 if s.removed_at is not null then raise exception 'Фотография уже удалена' using errcode='40001'; end if;
 if s.current_version_id is null then raise exception 'Нет загруженной фотографии' using errcode='22023'; end if;
 select count(*) into version_count from public.asset_versions where slot_id=s.id;
 if s.purge_token is not null then
  if s.purge_requested_by is distinct from uid then
   raise exception 'Удаление уже выполняется' using errcode='40001';
  end if;
  return jsonb_build_object('mode','hard','token',s.purge_token,'paths',
    (select coalesce(jsonb_agg(v.storage_path order by v.version_number),'[]'::jsonb)
     from public.asset_versions v where v.slot_id=s.id
      and v.library_source_path is null));
 end if;
 current_stage:=case s.kind
  when 'manager_reference' then t.status='to_do'
  when 'stylist_reference' then t.status='stylist'
  when 'ai' then t.status in ('in_progress','rework')
  when 'design' then t.status in ('design','design_rework')
  when 'test_screenshot' then t.status='testing'
  else false end;
 can_purge:=current_stage and s.review_state='pending'
  and not exists(select 1 from public.review_rejections r
     where r.slot_id=s.id or r.version_id in(select id from public.asset_versions where slot_id=s.id))
  and (s.kind<>'ai' or t.current_cycle=0)
  and (s.kind<>'design' or t.design_cycle=0)
  and (s.kind<>'test_screenshot' or not exists(select 1 from public.test_results where task_id=t.id));
 if not can_purge then
  update public.asset_slots set removed_at=now(),removed_by=uid where id=s.id;
  insert into public.task_events(task_id,actor_id,action,details)
   values(t.id,uid,'asset_removed',jsonb_build_object(
    'slot_id',s.id,'kind',s.kind,'mode','soft','versions_preserved',version_count));
  return jsonb_build_object('mode','soft','ok',true);
 end if;
 removal_token:=gen_random_uuid();
 update public.asset_slots
 set purge_token=removal_token,purge_started_at=now(),purge_requested_by=uid
 where id=s.id;
 return jsonb_build_object('mode','hard','token',removal_token,'paths',
   (select coalesce(jsonb_agg(v.storage_path order by v.version_number),'[]'::jsonb)
    from public.asset_versions v where v.slot_id=s.id
      and v.library_source_path is null));
end $function$;


-- The retention job must never purge an external shared-library source.
CREATE OR REPLACE FUNCTION public.crm_retention_claim(p_limit integer DEFAULT 40)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare claimed jsonb;
begin
 with replacements as materialized (
  select v.id, v.slot_id,
   lead(v.created_at) over (partition by v.slot_id order by v.version_number)
    as replaced_at
  from public.asset_versions v
 ),
 eligible as (
  select v.id
  from public.asset_versions v
  join replacements r on r.id=v.id
  join public.asset_slots s on s.id=v.slot_id
   left join lateral (
    select max(e.created_at) as reselected_at
    from public.task_events e
    where e.task_id=s.task_id and e.action='asset_version'
      and e.details->>'previous_version_id'=v.id::text
   ) last_reselect on true
  where s.removed_at is null
    and s.current_version_id is not null
    and s.current_version_id<>v.id
    and (r.replaced_at is not null or last_reselect.reselected_at is not null)
    and greatest(coalesce(r.replaced_at,'-infinity'::timestamptz),
                 coalesce(last_reselect.reselected_at,'-infinity'::timestamptz))
         <=now()-interval '7 days'
    and v.file_purged_at is null
    and v.library_source_path is null
    and (v.file_purge_claimed_at is null or v.file_purge_claimed_at<now()-interval '30 minutes')
  order by greatest(coalesce(r.replaced_at,'-infinity'::timestamptz),
                       coalesce(last_reselect.reselected_at,'-infinity'::timestamptz)),v.id
  limit least(greatest(coalesce(p_limit,40),1),40)
  for update of v,s skip locked
 ),
 updated as (
  update public.asset_versions v
  set file_purge_claimed_at=now(),
   file_purge_token=gen_random_uuid(),
   file_purge_attempts=v.file_purge_attempts+1,
   file_purge_error=null
  from eligible e where v.id=e.id
  returning v.id,v.storage_path,v.file_purge_token
 )
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',u.id, 'path',u.storage_path, 'claim_token',u.file_purge_token
  )),'[]'::jsonb) into claimed from updated u;
 return claimed;
end;
$function$;

