-- Consecutive authentication failures: 4 -> 1h, 5 -> 3h, 6 -> permanent.
-- Effective deactivation is enforced for every CRM session, not profiles.active.
ALTER TABLE public.app_users
 ADD COLUMN IF NOT EXISTS locked_permanently boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS lock_started_at timestamptz;

INSERT INTO public.app_permissions(key,label,group_name)
 VALUES ('security.unlock_accounts','Снимать блокировку входа сотрудника','Безопасность')
 ON CONFLICT (key) DO UPDATE SET label=excluded.label,group_name=excluded.group_name;

INSERT INTO public.app_roles(slug,name,description,is_system,active)
 VALUES ('technical_specialist','Тех. специалист',
  'Разблокировка учётных записей после неудачных попыток входа',true,true)
 ON CONFLICT (slug) DO UPDATE SET name=excluded.name,description=excluded.description,active=true;
INSERT INTO public.app_role_permissions(role_slug,permission_key)
 VALUES ('technical_specialist','security.unlock_accounts'),
        ('technical_specialist','staff.view')
 ON CONFLICT DO NOTHING;

-- Sessions issued before account suspension are invalid immediately.
CREATE OR REPLACE FUNCTION private.local_actor(p_token text)
 RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $actor$
 SELECT s.user_id FROM private.app_sessions s
 JOIN public.app_users u ON u.id=s.user_id
 JOIN public.profiles p ON p.id=u.id
 JOIN public.app_roles r ON r.slug=p.role
 WHERE s.token_digest=encode(extensions.digest(p_token,'sha256'),'hex')
   AND s.revoked_at IS NULL AND s.expires_at>now() AND p.active AND r.active
   AND NOT u.locked_permanently
   AND (u.locked_until IS NULL OR u.locked_until<=now())
 LIMIT 1
$actor$;

-- Every attempt locks the account row; a bad-password result is a JSON value
-- instead of an exception so transaction commits the failure counter.
CREATE OR REPLACE FUNCTION public.local_identity(p_action text,p_data jsonb)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $identity$
DECLARE
 u public.app_users%rowtype;
 tok text;
 valid_password boolean;
 uname text;
 failures integer;
 next_lock timestamptz;
 permanent boolean;
 reason text;
BEGIN
 IF p_action='login' THEN
   uname:=lower(btrim(coalesce(p_data->>'login','')));
   IF uname !~ '^[a-z][a-z0-9_.-]{2,39}$' THEN
    RAISE EXCEPTION 'Неверный логин или пароль' USING errcode='28P01';
   END IF;
   SELECT * INTO u FROM public.app_users WHERE login=uname FOR UPDATE;
   IF NOT FOUND THEN
     -- Preserve approximate nonexistent-account timing.
     PERFORM extensions.crypt(coalesce(p_data->>'password',''),extensions.gen_salt('bf',12));
     RAISE EXCEPTION 'Неверный логин или пароль' USING errcode='28P01';
   END IF;
   IF u.locked_permanently THEN
    RETURN jsonb_build_object(
     'error','Учётная запись заблокирована бессрочно после 6 неудачных попыток. Обратитесь к техническому специалисту.',
     'code','ACCOUNT_LOCKED_PERMANENT','failed_logins',u.failed_logins,'permanent',true);
   END IF;
   IF u.locked_until IS NOT NULL AND u.locked_until>now() THEN
    RETURN jsonb_build_object(
     'error','Учётная запись временно заблокирована. Вход будет доступен после окончания блокировки.',
     'code','ACCOUNT_LOCKED_TEMP','locked_until',u.locked_until,
     'failed_logins',u.failed_logins,'permanent',false);
   END IF;
   valid_password:=(u.password_hash=extensions.crypt(
      encode(extensions.digest(coalesce(p_data->>'password',''),'sha256'),'hex'),u.password_hash));
   IF NOT valid_password THEN
    failures:=least(u.failed_logins::integer+1,6);
    next_lock:=CASE failures WHEN 4 THEN now()+interval '1 hour'
                                  WHEN 5 THEN now()+interval '3 hours' ELSE NULL END;
    permanent:=(failures>=6);
    UPDATE public.app_users SET failed_logins=failures,
      locked_until=next_lock,locked_permanently=permanent,
      lock_started_at=CASE WHEN failures>=4 THEN now() ELSE NULL END
    WHERE id=u.id;
    IF failures>=4 THEN
      UPDATE private.app_sessions SET revoked_at=now()
      WHERE user_id=u.id AND revoked_at IS NULL;
    END IF;
    IF permanent THEN
     RETURN jsonb_build_object(
      'error','6 неудачных попыток. Учётная запись заблокирована бессрочно. Обратитесь к техническому специалисту.',
      'code','ACCOUNT_LOCKED_PERMANENT','failed_logins',failures,'permanent',true);
    ELSIF failures>=4 THEN
     RETURN jsonb_build_object(
      'error',CASE WHEN failures=4 THEN '4 неудачные попытки. Учётная запись заблокирована на 1 час.'
                                         ELSE '5 неудачных попыток. Учётная запись заблокирована на 3 часа.' END,
      'code','ACCOUNT_LOCKED_TEMP','locked_until',next_lock,
      'failed_logins',failures,'permanent',false);
    END IF;
    RETURN jsonb_build_object(
      'error','Неверный логин или пароль.',
      'code','INVALID_CREDENTIALS',
      'failed_logins',failures,'remaining_attempts',4-failures);
   END IF;
   IF NOT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role
     WHERE p.id=u.id AND p.active AND r.active) THEN
    RETURN jsonb_build_object('error','Учётная запись отключена администратором.',
      'code','ACCOUNT_DISABLED');
   END IF;
   -- Only a successful authentication clears the consecutive failure counter.
   UPDATE public.app_users SET failed_logins=0,locked_until=NULL,
     locked_permanently=false,lock_started_at=NULL WHERE id=u.id;
   tok:=encode(extensions.gen_random_bytes(32),'hex');
   INSERT INTO private.app_sessions(token_digest,user_id)
    VALUES(encode(extensions.digest(tok,'sha256'),'hex'),u.id);
   RETURN jsonb_build_object('token',tok,'id',u.id,'login',u.login,'expires_in',43200);
 ELSIF p_action='logout' THEN
   UPDATE private.app_sessions SET revoked_at=now()
    WHERE token_digest=encode(extensions.digest(coalesce(p_data->>'token',''),'sha256'),'hex');
   RETURN jsonb_build_object('ok',true);
 END IF;
 RAISE EXCEPTION 'Unsupported auth operation';
END $identity$;

-- A separate service-role RPC with a hard-coded technical specialist check.
-- Superuser and normal employee managers cannot clear security lockouts.
CREATE OR REPLACE FUNCTION public.local_account_security(
 p_token text,p_action text,p_user_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $security$
DECLARE
 actor uuid;
 is_technician boolean;
 target public.app_users%rowtype;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 is_technician:=private.user_role(actor)='technical_specialist'
    AND private.has_permission(actor,'security.unlock_accounts');
 IF p_action='list' THEN
   IF NOT (is_technician OR private.has_permission(actor,'employees.manage')
       OR private.has_permission(actor,'employees.manage_sales')) THEN
    RAISE EXCEPTION 'Нет прав для просмотра блокировок' USING errcode='42501';
   END IF;
   RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
    'user_id',u.id,'failed_logins',u.failed_logins,
    'locked_until',u.locked_until,'permanently_locked',u.locked_permanently,
    'is_locked',u.locked_permanently OR u.locked_until>now()
   ) ORDER BY u.full_name),'[]'::jsonb) FROM public.app_users u);
 ELSIF p_action='unlock' THEN
   IF NOT is_technician THEN
    RAISE EXCEPTION 'Разблокировать учётную запись может только технический специалист'
       USING errcode='42501';
   END IF;
   IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'Выберите сотрудника' USING errcode='22023';
   END IF;
   SELECT * INTO target FROM public.app_users WHERE id=p_user_id FOR UPDATE;
   IF NOT FOUND THEN
    RAISE EXCEPTION 'Сотрудник не найден' USING errcode='22023';
   END IF;
   IF NOT (target.locked_permanently OR target.locked_until>now()) THEN
    RAISE EXCEPTION 'У сотрудника нет действующей блокировки' USING errcode='22023';
   END IF;
   UPDATE public.app_users SET failed_logins=0,locked_until=NULL,
       locked_permanently=false,lock_started_at=NULL WHERE id=p_user_id;
   UPDATE private.app_sessions SET revoked_at=now() WHERE user_id=p_user_id AND revoked_at IS NULL;
   INSERT INTO public.role_audit(actor_id,action,subject,detail)
    VALUES(actor,'security.account_unlocked',p_user_id::text,
     jsonb_build_object('previous_failures',target.failed_logins,
      'previous_locked_until',target.locked_until,
      'previous_permanent',target.locked_permanently));
   RETURN jsonb_build_object('ok',true);
 END IF;
 RAISE EXCEPTION 'Unsupported security operation' USING errcode='22023';
END $security$;
REVOKE ALL ON FUNCTION public.local_account_security(text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_account_security(text,text,uuid) TO service_role;

-- A password reset is not an account-unlock operation, even for Superuser.
DO $patch$
DECLARE original_definition text; new_definition text;
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO original_definition
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='local_gateway'
 AND pg_get_function_identity_arguments(p.oid)='p_token text, p_op text, p_data jsonb';
 IF original_definition IS NULL THEN RAISE EXCEPTION 'CRM gateway not found'; END IF;
 new_definition:=replace(original_definition,
 'password_changed_at=now(),failed_logins=0,locked_until=null',
 'password_changed_at=now()');
 IF new_definition=original_definition THEN
  RAISE EXCEPTION 'Password reset clearing failures not found in gateway';
 END IF;
 EXECUTE new_definition;
END $patch$;