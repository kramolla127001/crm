-- Standalone storage authorization. No object is uploaded or removed by SQL.
-- The old metadata-only sync remains available to the currently deployed
-- Gateway until coordinated publication; new source uses the token-bound RPC.
CREATE OR REPLACE FUNCTION public.local_stylist_storage_access(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE uid uuid:=private.local_actor(p_token);
BEGIN
 IF uid IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_global_allowed(uid,'storage.view')
 THEN RAISE EXCEPTION 'Storage access denied' USING errcode='42501'; END IF;
 RETURN jsonb_build_object('actor_id',uid,'can_manage',private.crm_global_allowed(uid,'storage.manage'));
END;
$f$;
CREATE OR REPLACE FUNCTION public.local_stylist_storage_manage_access(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE uid uuid:=private.local_actor(p_token);
BEGIN
 IF uid IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_global_allowed(uid,'storage.view') OR NOT private.crm_global_allowed(uid,'storage.manage')
 THEN RAISE EXCEPTION 'Storage management denied' USING errcode='42501'; END IF;
 RETURN jsonb_build_object('actor_id',uid,'can_manage',true);
END;
$f$;

-- Folder creation only modifies the logical folder registry, therefore the
-- permission check and database write can share a single transaction.
CREATE FUNCTION public.local_stylist_storage_mkdir(p_token text,p_parent text,p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE uid uuid; v_path text;
BEGIN
 uid:=private.crm_global_mutation_actor(p_token,ARRAY['storage.view','storage.manage']::text[]);
 IF p_parent IS NULL OR length(p_parent)>500 OR left(p_parent,1)='/' OR right(p_parent,1)='/'
 OR position(chr(92) IN p_parent)>0 OR p_parent ~ '[[:cntrl:]]' OR p_parent ~ '(^|/)[.]{1,2}(/|$)'
 OR position('//' IN p_parent)>0
 OR p_name IS NULL OR length(p_name) NOT BETWEEN 1 AND 100 OR p_name<>btrim(p_name)
 OR left(p_name,1)='.' OR right(p_name,1)='.' OR position('/' IN p_name)>0
 OR position(chr(92) IN p_name)>0 OR p_name ~ '[[:cntrl:]]'
 THEN RAISE EXCEPTION 'Invalid folder name or path' USING errcode='22023'; END IF;
 v_path:=CASE WHEN p_parent='' THEN p_name ELSE p_parent||'/'||p_name END;
 IF length(v_path)>500 THEN RAISE EXCEPTION 'Folder path too long' USING errcode='22023'; END IF;
 IF p_parent<>'' THEN
  PERFORM 1 FROM public.stylist_library_folders WHERE storage_path=p_parent FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Parent folder unavailable' USING errcode='22023'; END IF;
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('crm.storage.folder:'||v_path,0));
 IF EXISTS(SELECT 1 FROM public.stylist_library_folders WHERE storage_path=v_path)
 OR EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='stylist-library'
   AND o.archived_at IS NULL AND NOT coalesce(o.is_delete_marker,false)
   AND (o.name=v_path OR left(o.name,length(v_path)+1)=v_path||'/'))
 THEN RAISE EXCEPTION 'Folder or file already exists' USING errcode='23505'; END IF;
 INSERT INTO public.stylist_library_folders(storage_path,name_ru) VALUES(v_path,p_name);
 INSERT INTO public.role_audit(actor_id,action,subject)
 VALUES(uid,'storage.folder.created',v_path);
 RETURN jsonb_build_object('ok',true,'path',v_path,'name',p_name);
END;
$f$;

-- Sync is a derived metadata operation, not a way to upload or delete objects.
-- A reader may refresh the derived catalog, but cannot change display labels.
CREATE FUNCTION public.local_stylist_storage_sync(p_token text,p_folder text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 PERFORM private.crm_global_mutation_actor(p_token,ARRAY['storage.view']::text[]);
 RETURN public.local_stylist_library_sync(p_folder);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_stylist_storage_access(text),public.local_stylist_storage_manage_access(text),
 public.local_stylist_storage_mkdir(text,text,text),public.local_stylist_storage_sync(text,text)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_stylist_storage_access(text),public.local_stylist_storage_manage_access(text),
 public.local_stylist_storage_mkdir(text,text,text),public.local_stylist_storage_sync(text,text)
 TO service_role;
