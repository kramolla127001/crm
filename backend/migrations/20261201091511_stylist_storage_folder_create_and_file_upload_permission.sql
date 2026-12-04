-- Applied in Supabase on 2026-12-01 (version 20261201091511).
-- Separate writer right, requiring storage.view as well for all operations.
INSERT INTO public.app_permissions (key,label,group_name)
VALUES ('storage.manage','Добавлять файлы и создавать папки в хранилище','Хранилище')
ON CONFLICT (key) DO UPDATE SET label=EXCLUDED.label,group_name=EXCLUDED.group_name;

CREATE OR REPLACE FUNCTION public.local_stylist_storage_manage_access(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE uid uuid;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла или доступ отключён' USING ERRCODE='28000';
 END IF;
 IF NOT private.has_permission(uid,'storage.view')
 OR NOT private.has_permission(uid,'storage.manage') THEN
  RAISE EXCEPTION 'Нет прав для изменения хранилища' USING ERRCODE='42501';
 END IF;
 RETURN jsonb_build_object('actor_id',uid);
END;
$function$;
REVOKE ALL ON FUNCTION public.local_stylist_storage_manage_access(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_storage_manage_access(text) TO service_role;
