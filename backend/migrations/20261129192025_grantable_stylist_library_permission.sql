-- Independent, grantable right for the private stylist photo library.
INSERT INTO public.app_permissions(key,label,group_name)
VALUES('files.use_stylist_library','Использовать библиотеку фотографий Supabase','Материалы')
ON CONFLICT (key) DO UPDATE
SET label=EXCLUDED.label,group_name=EXCLUDED.group_name;

-- Retain current stylist access. Other roles must be assigned explicitly.
INSERT INTO public.app_role_permissions(role_slug,permission_key)
VALUES('stylist','files.use_stylist_library')
ON CONFLICT DO NOTHING;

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
 SELECT * INTO t FROM public.tasks WHERE id=p_task_id;
 IF NOT FOUND OR t.stylist_id IS DISTINCT FROM uid
    OR t.status<>'stylist'
    OR t.workflow_stage_id IS DISTINCT FROM 'styling.active'
    OR NOT private.has_permission(uid,'files.upload_stylist')
    OR NOT private.has_permission(uid,'files.use_stylist_library') THEN
  RAISE EXCEPTION 'Библиотека доступна только назначенному исполнителю с разрешением на этапе «Стилизация: В работе»'
   USING ERRCODE='42501';
 END IF;
 RETURN jsonb_build_object('actor_id',uid,'task_id',p_task_id);
END
$function$;
REVOKE ALL ON FUNCTION public.local_stylist_library_access(text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_stylist_library_access(text,uuid) TO service_role;
