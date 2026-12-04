-- Snapshot of production migration staff_self_login_and_optional_telegram_id_20261124.
-- Already applied in Supabase project oyrpoxnmprwomcbkjgfv.
-- Keep under backend/migrations rather than Lovable-managed supabase/migrations/.
-- Ensures only the account owner can change a login; adds separate nullable
-- Telegram ID fields to the CRM credential and public profile records.
ALTER TABLE public.app_users ADD COLUMN IF NOT EXISTS telegram_id text;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS telegram_id text;
ALTER TABLE public.app_users ADD CONSTRAINT app_users_telegram_id_format
 CHECK (telegram_id IS NULL OR telegram_id ~ '^[1-9][0-9]{0,19}$');
ALTER TABLE public.profiles ADD CONSTRAINT profiles_telegram_id_format
 CHECK (telegram_id IS NULL OR telegram_id ~ '^[1-9][0-9]{0,19}$');
COMMENT ON COLUMN public.app_users.telegram_id IS 'Optional numeric Telegram user ID as text, separate from username';
COMMENT ON COLUMN public.profiles.telegram_id IS 'Optional numeric Telegram user ID for the CRM staff profile';

CREATE OR REPLACE FUNCTION private.create_local_profile()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 INSERT INTO public.profiles(id,full_name,telegram,telegram_id,role,active)
 VALUES(new.id,new.full_name,new.telegram,new.telegram_id,'pending',true);
 RETURN new;
END $function$;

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
 next_login text;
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
 next_login:=lower(btrim(coalesce(p_data->>'login',previous_login)));
 next_name:=btrim(coalesce(p_data->>'full_name',''));
 next_telegram:=btrim(coalesce(p_data->>'telegram',''));
 next_telegram_id:=CASE WHEN p_data ? 'telegram_id'
  THEN nullif(btrim(coalesce(p_data->>'telegram_id','')),'')
  ELSE previous_telegram_id END;
 IF NOT (next_login ~ '^[a-z][a-z0-9_.-]{2,39}$')
    OR char_length(next_name)<2 OR char_length(next_name)>160
    OR char_length(next_telegram)>100
    OR (next_telegram_id IS NOT NULL AND next_telegram_id !~ '^[1-9][0-9]{0,19}$') THEN
  RAISE EXCEPTION 'Некорректный логин, ФИО, Telegram или Telegram Id' USING errcode='22023';
 END IF;
 IF actor_id<>employee_id AND next_login<>previous_login THEN
  RAISE EXCEPTION 'Нельзя изменить логин другого сотрудника' USING errcode='42501';
 END IF;
 IF actor_id=employee_id AND next_login<>previous_login
    AND EXISTS(SELECT 1 FROM public.app_users WHERE lower(login)=next_login AND id<>employee_id) THEN
  RAISE EXCEPTION 'Такой логин уже занят' USING errcode='23505';
 END IF;
 UPDATE public.app_users
 SET login=CASE WHEN actor_id=employee_id THEN next_login ELSE login END,
     full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=employee_id;
 UPDATE public.profiles
 SET full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=employee_id;
 INSERT INTO public.role_audit(actor_id,action,subject,detail)
 VALUES(actor_id,'employee.data_updated',employee_id::text,
  jsonb_build_object('login',CASE WHEN actor_id=employee_id THEN next_login ELSE previous_login END));
 RETURN jsonb_build_object('id',employee_id,
  'login',CASE WHEN actor_id=employee_id THEN next_login ELSE previous_login END,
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
 next_login text;
 next_name text;
 next_telegram text;
 next_telegram_id text;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 IF NOT private.has_permission(uid,'profile.edit_self') THEN
  RAISE EXCEPTION 'Редактирование профиля запрещено настройками роли';
 END IF;
 next_login:=lower(btrim(coalesce(p_data->>'login','')));
 next_name:=btrim(coalesce(p_data->>'full_name',''));
 next_telegram:=btrim(coalesce(p_data->>'telegram',''));
 SELECT telegram_id INTO next_telegram_id
 FROM public.app_users WHERE id=uid FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Пользователь не найден'; END IF;
 IF p_data ? 'telegram_id' THEN
  next_telegram_id:=nullif(btrim(coalesce(p_data->>'telegram_id','')),'');
 END IF;
 IF NOT (next_login ~ '^[a-z][a-z0-9_.-]{2,39}$')
    OR char_length(next_name)<2 OR char_length(next_name)>160
    OR char_length(next_telegram)>100
    OR (next_telegram_id IS NOT NULL AND next_telegram_id !~ '^[1-9][0-9]{0,19}$') THEN
  RAISE EXCEPTION 'Некорректный логин, имя, Telegram или Telegram Id' USING errcode='22023';
 END IF;
 UPDATE public.app_users
 SET login=next_login,full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=uid;
 UPDATE public.profiles SET full_name=next_name,telegram=next_telegram,telegram_id=next_telegram_id
 WHERE id=uid;
 INSERT INTO public.role_audit(actor_id,action,subject,detail)
 VALUES(uid,'profile.updated',uid::text,jsonb_build_object('login',next_login));
 RETURN jsonb_build_object('id',uid,'login',next_login,
  'full_name',next_name,'telegram',next_telegram,'telegram_id',next_telegram_id);
END $function$;

-- Minimal gateway extension: store Telegram Id for newly created staff.
-- The staff_create arm is the only gateway route changed.
DO $modify_staff_create$
DECLARE
 definition text;
 needle text := $needle$  record_id:=private.issue_local_account(lower(btrim(p_data->>'login')),p_data->>'password',
    p_data->>'full_name',coalesce(p_data->>'telegram',''));
$needle$;
 replacement text := $replace$  record_id:=private.issue_local_account(lower(btrim(p_data->>'login')),p_data->>'password',
    p_data->>'full_name',coalesce(p_data->>'telegram',''));
  if p_data ? 'telegram_id' then
   if nullif(btrim(coalesce(p_data->>'telegram_id','')),'') is not null
      and btrim(p_data->>'telegram_id') !~ '^[1-9][0-9]{0,19}$' then
    raise exception 'Telegram Id должен содержать от 1 до 20 цифр' using errcode='22023';
   end if;
   update public.app_users set telegram_id=nullif(btrim(p_data->>'telegram_id'),'')
    where id=record_id;
   update public.profiles set telegram_id=nullif(btrim(p_data->>'telegram_id'),'')
    where id=record_id;
  end if;
$replace$;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO definition;
 IF position(needle in definition)=0 THEN
  RAISE EXCEPTION 'Expected CRM staff_create section was not found; gateway unchanged';
 END IF;
 EXECUTE replace(definition,needle,replacement);
END $modify_staff_create$;
