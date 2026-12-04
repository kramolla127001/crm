-- Pre-upload manager references before a task exists. Upload drafts are private,
-- owned by a CRM account, and become real task assets in one DB transaction.
CREATE TABLE IF NOT EXISTS private.task_creation_drafts (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
 state text NOT NULL DEFAULT 'open' CHECK (state IN ('open','cancelling')),
 created_at timestamptz NOT NULL DEFAULT now(),
 expires_at timestamptz NOT NULL DEFAULT now()+interval '24 hours'
);
CREATE TABLE IF NOT EXISTS private.task_creation_files (
 id uuid PRIMARY KEY,
 draft_id uuid NOT NULL REFERENCES private.task_creation_drafts(id) ON DELETE CASCADE,
 ordinal integer NOT NULL,
 filename text NOT NULL,
 mime_type text NOT NULL,
 storage_path text NOT NULL UNIQUE,
 state text NOT NULL DEFAULT 'uploading'
  CHECK(state IN ('uploading','uploaded','removing')),
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(draft_id,ordinal)
);
CREATE INDEX IF NOT EXISTS task_creation_drafts_expiry_idx
 ON private.task_creation_drafts(expires_at);
REVOKE ALL ON private.task_creation_drafts,private.task_creation_files
 FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION private.task_draft_start(p_actor uuid)
RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE draft uuid;
BEGIN
 IF NOT private.has_permission(p_actor,'tasks.create')
 OR NOT private.has_permission(p_actor,'files.upload_manager') THEN
  RAISE EXCEPTION 'Нет прав на создание заявки или загрузку её фотографий'
   USING errcode='42501';
 END IF;
 INSERT INTO private.task_creation_drafts(owner_id) VALUES(p_actor) RETURNING id INTO draft;
 RETURN jsonb_build_object('draft_id',draft);
END $fn$;

CREATE OR REPLACE FUNCTION private.task_draft_file_prepare(
 p_actor uuid,p_draft uuid,p_file uuid,p_filename text,p_mime text
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE d private.task_creation_drafts%rowtype;
 extension text;
 ordinal integer;
 path text;
BEGIN
 SELECT * INTO d FROM private.task_creation_drafts
 WHERE id=p_draft AND owner_id=p_actor FOR UPDATE;
 IF NOT FOUND OR d.state<>'open' OR d.expires_at<now() THEN
  RAISE EXCEPTION 'Черновик загрузки недоступен' USING errcode='42501';
 END IF;
 IF NOT private.has_permission(p_actor,'tasks.create')
 OR NOT private.has_permission(p_actor,'files.upload_manager') THEN
  RAISE EXCEPTION 'Недостаточно прав' USING errcode='42501';
 END IF;
 IF p_file IS NULL OR length(coalesce(p_filename,'')) NOT BETWEEN 1 AND 200 THEN
  RAISE EXCEPTION 'Некорректное название фотографии' USING errcode='22023';
 END IF;
 extension:=CASE p_mime WHEN 'image/jpeg' THEN 'jpg'
  WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp'
  WHEN 'image/gif' THEN 'gif' ELSE NULL END;
 IF extension IS NULL THEN
  RAISE EXCEPTION 'Неподдерживаемый формат' USING errcode='22023';
 END IF;
 IF (SELECT count(*) FROM private.task_creation_files WHERE draft_id=p_draft)>=15 THEN
  RAISE EXCEPTION 'Нельзя прикрепить более 15 фотографий' USING errcode='22023';
 END IF;
 SELECT coalesce(max(f.ordinal),0)+1 INTO ordinal
 FROM private.task_creation_files f WHERE f.draft_id=p_draft;
 path:=p_draft::text||'/'||p_file::text||'/'||gen_random_uuid()::text||'.'||extension;
 INSERT INTO private.task_creation_files(id,draft_id,ordinal,filename,mime_type,storage_path)
 VALUES(p_file,p_draft,ordinal,p_filename,p_mime,path);
 RETURN jsonb_build_object('path',path,'file_id',p_file);
END $fn$;

CREATE OR REPLACE FUNCTION private.task_draft_file_complete(
 p_actor uuid,p_draft uuid,p_file uuid
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE path text;
BEGIN
 PERFORM 1 FROM private.task_creation_drafts
 WHERE id=p_draft AND owner_id=p_actor AND state='open' AND expires_at>now()
 FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Черновик загрузки закрыт' USING errcode='40001'; END IF;
 SELECT f.storage_path INTO path FROM private.task_creation_files f
 WHERE f.id=p_file AND f.draft_id=p_draft AND f.state='uploading' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Фотография больше не ожидает загрузку' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects
  WHERE bucket_id='task-assets' AND name=path) THEN
  RAISE EXCEPTION 'Фотография не найдена в хранилище' USING errcode='40001';
 END IF;
 UPDATE private.task_creation_files SET state='uploaded'
 WHERE id=p_file AND draft_id=p_draft;
 RETURN jsonb_build_object('ok',true,'file_id',p_file);
END $fn$;

CREATE OR REPLACE FUNCTION private.task_draft_cleanup_prepare(
 p_actor uuid,p_draft uuid,p_file uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 PERFORM 1 FROM private.task_creation_drafts
 WHERE id=p_draft AND owner_id=p_actor FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('paths','[]'::jsonb); END IF;
 IF p_file IS NULL THEN
  UPDATE private.task_creation_drafts SET state='cancelling' WHERE id=p_draft;
  UPDATE private.task_creation_files SET state='removing'
   WHERE draft_id=p_draft;
 ELSE
  UPDATE private.task_creation_files SET state='removing'
   WHERE draft_id=p_draft AND id=p_file;
 END IF;
 RETURN jsonb_build_object('paths',coalesce((
  SELECT jsonb_agg(f.storage_path ORDER BY f.ordinal)
  FROM private.task_creation_files f
  WHERE f.draft_id=p_draft AND f.state='removing'
  AND (p_file IS NULL OR f.id=p_file)
 ),'[]'::jsonb));
END $fn$;

CREATE OR REPLACE FUNCTION private.task_draft_cleanup_finalize(
 p_actor uuid,p_draft uuid,p_file uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
BEGIN
 PERFORM 1 FROM private.task_creation_drafts
 WHERE id=p_draft AND owner_id=p_actor FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',true); END IF;
 IF p_file IS NULL THEN
  IF EXISTS(SELECT 1 FROM private.task_creation_files
    WHERE draft_id=p_draft AND state<>'removing') THEN
   RAISE EXCEPTION 'Черновик занят загрузкой' USING errcode='40001';
  END IF;
  DELETE FROM private.task_creation_drafts WHERE id=p_draft AND state='cancelling';
 ELSE
  DELETE FROM private.task_creation_files
   WHERE draft_id=p_draft AND id=p_file AND state='removing';
 END IF;
 RETURN jsonb_build_object('ok',true);
END $fn$;

CREATE OR REPLACE FUNCTION private.task_draft_commit(
 p_actor uuid,p_draft uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE d private.task_creation_drafts%rowtype;
 f private.task_creation_files%rowtype;
 task_result jsonb;
 version_id uuid;
 task_record public.tasks%rowtype;
 seq integer:=0;
 total integer;
BEGIN
 SELECT * INTO d FROM private.task_creation_drafts
 WHERE id=p_draft AND owner_id=p_actor FOR UPDATE;
 IF NOT FOUND OR d.state<>'open' OR d.expires_at<now() THEN
  RAISE EXCEPTION 'Черновик загрузки недоступен' USING errcode='42501';
 END IF;
 IF NOT private.has_permission(p_actor,'tasks.create')
 OR NOT private.has_permission(p_actor,'files.upload_manager') THEN
  RAISE EXCEPTION 'Недостаточно прав' USING errcode='42501';
 END IF;
 SELECT count(*) INTO total FROM private.task_creation_files WHERE draft_id=p_draft;
 IF total<1 OR total>15 OR EXISTS(
   SELECT 1 FROM private.task_creation_files f WHERE f.draft_id=p_draft
   AND (f.state<>'uploaded' OR NOT EXISTS(
    SELECT 1 FROM storage.objects o WHERE o.bucket_id='task-assets'
    AND o.name=f.storage_path))
 ) THEN RAISE EXCEPTION 'Дождитесь загрузки всех фотографий' USING errcode='22023'; END IF;
 -- The task ID is the private draft ID, so Storage objects are already in the
 -- final task/slot path. No non-transactional file moves or duplicate bytes.
 task_result:=public.task_transition('create',p_draft,NULL,p_payload);
 FOR f IN SELECT * FROM private.task_creation_files
   WHERE draft_id=p_draft ORDER BY ordinal LOOP
  seq:=seq+1;
  INSERT INTO public.asset_slots(id,task_id,kind,slot_number)
   VALUES(f.id,p_draft,'manager_reference',seq);
  INSERT INTO public.asset_versions(slot_id,version_number,storage_path,
    filename,mime_type,created_by)
   VALUES(f.id,1,f.storage_path,f.filename,f.mime_type,p_actor)
   RETURNING id INTO version_id;
  UPDATE public.asset_slots SET current_version_id=version_id
   WHERE id=f.id;
  INSERT INTO public.task_events(task_id,actor_id,action,details)
   VALUES(p_draft,p_actor,'asset_version',
    jsonb_build_object('slot_id',f.id,'kind','manager_reference','version',1));
 END LOOP;
 DELETE FROM private.task_creation_drafts WHERE id=p_draft;
 SELECT * INTO task_record FROM public.tasks WHERE id=p_draft;
 RETURN jsonb_build_object('task',to_jsonb(task_record));
END $fn$;

-- Enforce that caller-specified task IDs only refer to a live draft owned by
-- the authenticated actor; ordinary task creation still uses a fresh UUID.
DO $task_draft_task_transition$
DECLARE definition text;
 old_stmt text:=$old_stmt$  insert into public.tasks(category_id,product_url,ld_article,description,requested_photos,source_url,priority,created_by,deadline_at)
  values(c.id,$old_stmt$;
 new_stmt text:=$new_stmt$  if p_task_id is not null AND NOT EXISTS(
   SELECT 1 FROM private.task_creation_drafts
   WHERE id=p_task_id AND owner_id=uid AND state='open' AND expires_at>now()
  ) THEN
   RAISE EXCEPTION 'Не разрешён идентификатор новой заявки' USING errcode='42501';
  END IF;
  insert into public.tasks(id,category_id,product_url,ld_article,description,requested_photos,source_url,priority,created_by,deadline_at)
  values(coalesce(p_task_id,gen_random_uuid()),c.id,$new_stmt$;
BEGIN
 SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
 INTO definition;
 IF position(new_stmt in definition)>0 THEN RETURN; END IF;
 IF position(old_stmt in definition)=0 THEN
  RAISE EXCEPTION 'Create task function changed: cannot install upload drafts';
 END IF;
 EXECUTE replace(definition,old_stmt,new_stmt);
END $task_draft_task_transition$;

DO $task_draft_gateway$
DECLARE definition text;
 old_stmt text:=$old_stmt$elsif p_op='task_command' then
  requested_task_id:=nullif(p_data->>'task_id','')::uuid;$old_stmt$;
 new_stmt text:=$new_stmt$elsif p_op='task_draft_begin' then
  return private.task_draft_start(uid);
 elsif p_op='task_draft_file_prepare' then
  return private.task_draft_file_prepare(uid,(p_data->>'draft_id')::uuid,
   (p_data->>'file_id')::uuid,p_data->>'filename',p_data->>'mime_type');
 elsif p_op='task_draft_file_complete' then
  return private.task_draft_file_complete(uid,(p_data->>'draft_id')::uuid,
   (p_data->>'file_id')::uuid);
 elsif p_op='task_draft_cleanup_prepare' then
  return private.task_draft_cleanup_prepare(uid,(p_data->>'draft_id')::uuid,
   nullif(p_data->>'file_id','')::uuid);
 elsif p_op='task_draft_cleanup_finalize' then
  return private.task_draft_cleanup_finalize(uid,(p_data->>'draft_id')::uuid,
   nullif(p_data->>'file_id','')::uuid);
 elsif p_op='task_draft_commit' then
  return private.task_draft_commit(uid,(p_data->>'draft_id')::uuid,
   coalesce(p_data->'payload','{}'::jsonb));
 elsif p_op='task_command' then
  requested_task_id:=nullif(p_data->>'task_id','')::uuid;$new_stmt$;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
 INTO definition;
 IF position(new_stmt in definition)>0 THEN RETURN; END IF;
 IF position(old_stmt in definition)=0 THEN
  RAISE EXCEPTION 'CRM gateway changed: cannot install upload drafts';
 END IF;
 EXECUTE replace(definition,old_stmt,new_stmt);
END $task_draft_gateway$;

-- Internal helpers are invoked only after local_gateway verified the CRM token.
REVOKE ALL ON FUNCTION private.task_draft_start(uuid),
 private.task_draft_file_prepare(uuid,uuid,uuid,text,text),
 private.task_draft_file_complete(uuid,uuid,uuid),
 private.task_draft_cleanup_prepare(uuid,uuid,uuid),
 private.task_draft_cleanup_finalize(uuid,uuid,uuid),
 private.task_draft_commit(uuid,uuid,jsonb) FROM PUBLIC,anon,authenticated;
