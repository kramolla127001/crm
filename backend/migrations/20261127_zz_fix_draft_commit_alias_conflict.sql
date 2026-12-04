-- Fix SQLSTATE 42702: a PL/pgSQL record named "f" shadowed the table
-- alias "f" inside EXISTS during task_draft_commit.
-- Rename the loop record without changing authorization or the transaction.
CREATE OR REPLACE FUNCTION private.task_draft_commit(
 p_actor uuid,p_draft uuid,p_payload jsonb
) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $fn$
DECLARE d private.task_creation_drafts%rowtype;
 draft_file private.task_creation_files%rowtype;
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
 FOR draft_file IN SELECT * FROM private.task_creation_files
   WHERE draft_id=p_draft ORDER BY ordinal LOOP
  seq:=seq+1;
  INSERT INTO public.asset_slots(id,task_id,kind,slot_number)
   VALUES(draft_file.id,p_draft,'manager_reference',seq);
  INSERT INTO public.asset_versions(slot_id,version_number,storage_path,
    filename,mime_type,created_by)
   VALUES(draft_file.id,1,draft_file.storage_path,draft_file.filename,draft_file.mime_type,p_actor)
   RETURNING id INTO version_id;
  UPDATE public.asset_slots SET current_version_id=version_id
   WHERE id=draft_file.id;
  INSERT INTO public.task_events(task_id,actor_id,action,details)
   VALUES(p_draft,p_actor,'asset_version',
    jsonb_build_object('slot_id',draft_file.id,'kind','manager_reference','version',1));
 END LOOP;
 DELETE FROM private.task_creation_drafts WHERE id=p_draft;
 SELECT * INTO task_record FROM public.tasks WHERE id=p_draft;
 RETURN jsonb_build_object('task',to_jsonb(task_record));
END $fn$;

