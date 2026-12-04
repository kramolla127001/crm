-- Production migration 20261201083606 already applied in Supabase.
-- Superuser receives this permission by existing superuser RBAC bypass.
INSERT INTO public.app_permissions (key,label,group_name)
VALUES ('storage.view','Просматривать раздел «Хранилище»','Хранилище')
ON CONFLICT (key) DO UPDATE SET label=EXCLUDED.label,group_name=EXCLUDED.group_name;

CREATE OR REPLACE FUNCTION public.local_stylist_storage_access(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE uid uuid;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла или доступ отключён' USING ERRCODE='28000';
 END IF;
 IF NOT private.has_permission(uid,'storage.view') THEN
  RAISE EXCEPTION 'Нет прав для просмотра хранилища' USING ERRCODE='42501';
 END IF;
 RETURN jsonb_build_object('actor_id',uid);
END;
$function$;
REVOKE ALL ON FUNCTION public.local_stylist_storage_access(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_storage_access(text) TO service_role;
