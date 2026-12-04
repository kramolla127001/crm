-- RBAC phase 1: CRM logins are immutable through application APIs, including Superuser.
-- Initial login assignment on account creation is unchanged; SQL administration remains possible.
-- The functions retain strict session, role, profile and Telegram validation.

CREATE OR REPLACE FUNCTION public.local_employee_update(p_token text, p_data jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 actor_id uuid;
 employee_id uuid;
 previous_login text;
 previous_telegram_id text;
 next_name text;
 next_telegram text;
 next_telegram_id text;
BEGIN
 actor_id:=private.local_actor(p_token);
 IF actor_id IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла' USING errcode='28000';
 END IF;
 IF NOT private.has_permission(actor_id,'employees.manage') THEN
  RAISE EXCEPTION 'Недостаточно прав для изменения данных сотрудника' USING errcode='42501';
 END IF;
 employee_id:=nullif(p_data->>'user_id','')::uuid;
 IF employee_id IS NULL THEN RAISE EXCEPTION 'Не указан сотрудник' USING errcode='22023'; END IF;
 PERFORM 1 FROM public.profiles WHERE id=employee_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Сотрудник не найден' USING errcode='22023'; END IF;
 IF private.user_role(employee_id)='superuser' AND private.user_role(actor_id)<>'superuser' THEN
  RAISE EXCEPTION 'Редактировать данные Superuser может только Superuser' USING errcode='42501';
 END IF;
 SELECT login,telegram_id INTO previous_login,previous_telegram_id
 FROM public.app_users WHERE id=employee_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Учётная запись не найдена'; END IF;
 IF p_data ? 'login' AND lower(btrim(coalesce(p_data->>'login',''))) <> previous_login THEN
  RAISE EXCEPTION 'Изменить логин можно только через базу данных' USING errcode='42501';
 END IF;
 next_name:=btrim(coalesce(p_data->>'full_name',''));
 next_telegram:=btrim(coalesce(p_data->>'telegram',''));
 next_telegram_id:=CASE WHEN p_data ? 'telegram_id'
  THEN nullif(btrim(coalesce(p_data->>'telegram_id','')),'')
  ELSE previous_telegram_id END;
 IF char_length(next_name)<2 OR char_length(next_name)>160
    OR char_length(next_telegram)>100
    OR (next_telegram_id IS NOT NULL AND next_telegram_id !~ '^[1-9][0-9]{0,19}$') THEN
  RAISE EXCEPTION 'Некорректные ФИО, Telegram или Telegram Id' USING errcode='22023';
 END IF;
 UPDATE public.app_users
 SET full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=employee_id;
 UPDATE public.profiles
 SET full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=employee_id;
 INSERT INTO public.role_audit(actor_id,action,subject,detail)
 VALUES(actor_id,'employee.data_updated',employee_id::text,
  jsonb_build_object('fields',jsonb_build_array('full_name','telegram','telegram_id')));
 RETURN jsonb_build_object('id',employee_id,
  'login',previous_login,
  'full_name',next_name,'telegram',next_telegram,'telegram_id',next_telegram_id);
END $function$;

CREATE OR REPLACE FUNCTION public.local_profile_update(p_token text, p_data jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 uid uuid;
 previous_login text;
 next_name text;
 next_telegram text;
 next_telegram_id text;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 IF NOT private.has_permission(uid,'profile.edit_self') THEN
  RAISE EXCEPTION 'Редактирование профиля запрещено настройками роли';
 END IF;
 next_name:=btrim(coalesce(p_data->>'full_name',''));
 next_telegram:=btrim(coalesce(p_data->>'telegram',''));
 SELECT login,telegram_id INTO previous_login,next_telegram_id
 FROM public.app_users WHERE id=uid FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Пользователь не найден'; END IF;
 IF p_data ? 'login' AND lower(btrim(coalesce(p_data->>'login',''))) <> previous_login THEN
  RAISE EXCEPTION 'Изменить логин можно только через базу данных' USING errcode='42501';
 END IF;
 IF p_data ? 'telegram_id' THEN
  next_telegram_id:=nullif(btrim(coalesce(p_data->>'telegram_id','')),'');
 END IF;
 IF char_length(next_name)<2 OR char_length(next_name)>160
    OR char_length(next_telegram)>100
    OR (next_telegram_id IS NOT NULL AND next_telegram_id !~ '^[1-9][0-9]{0,19}$') THEN
  RAISE EXCEPTION 'Некорректные имя, Telegram или Telegram Id' USING errcode='22023';
 END IF;
 UPDATE public.app_users
 SET full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=uid;
 UPDATE public.profiles SET full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=uid;
 INSERT INTO public.role_audit(actor_id,action,subject,detail)
 VALUES(uid,'profile.updated',uid::text,jsonb_build_object('fields',jsonb_build_array('full_name','telegram','telegram_id')));
 RETURN jsonb_build_object('id',uid,'login',previous_login,
  'full_name',next_name,'telegram',next_telegram,'telegram_id',next_telegram_id);
END $function$;

UPDATE public.app_permissions
SET label='Редактировать свои данные: ФИО и Telegram'
WHERE key='profile.edit_self';
