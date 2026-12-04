-- Make lockout administration available to Superuser without conflating it
-- with manual profile deactivation. Existing 4/5/6 escalation stays intact.
CREATE OR REPLACE FUNCTION public.local_account_security(
 p_token text, p_action text, p_user_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $security$
DECLARE
 actor uuid;
 actor_role text;
 is_technician boolean;
 is_superuser boolean;
 target public.app_users%rowtype;
 was_active boolean;
 had_lock boolean;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла' USING errcode='28000';
 END IF;
 actor_role:=private.user_role(actor);
 is_superuser:=(actor_role='superuser');
 is_technician:=(actor_role='technical_specialist'
     AND private.has_permission(actor,'security.unlock_accounts'));

 IF p_action='list' THEN
  IF NOT (is_superuser OR is_technician
      OR private.has_permission(actor,'employees.manage')
      OR private.has_permission(actor,'employees.manage_sales')) THEN
   RAISE EXCEPTION 'Нет прав для просмотра блокировок' USING errcode='42501';
  END IF;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
   'user_id',u.id,'failed_logins',u.failed_logins,
   'locked_until',u.locked_until,'permanently_locked',u.locked_permanently,
   'is_locked',u.locked_permanently OR u.locked_until>now()
  ) ORDER BY u.full_name),'[]'::jsonb) FROM public.app_users u);
 END IF;

 IF p_action NOT IN ('unlock','activate') THEN
  RAISE EXCEPTION 'Unsupported security operation' USING errcode='22023';
 END IF;
 -- A technician can remove the security ban without changing manual active.
 -- Only Superuser can also activate a manually disabled profile.
 IF p_action='activate' AND NOT is_superuser THEN
  RAISE EXCEPTION 'Восстанавливать доступ через Активен может только суперпользователь'
   USING errcode='42501';
 ELSIF p_action='unlock' AND NOT (is_superuser OR is_technician) THEN
  RAISE EXCEPTION 'Разблокировать учётную запись может только суперпользователь или технический специалист'
   USING errcode='42501';
 END IF;
 IF p_user_id IS NULL THEN
  RAISE EXCEPTION 'Выберите сотрудника' USING errcode='22023';
 END IF;

 -- Serialize against local_identity login attempts.
 SELECT * INTO target FROM public.app_users WHERE id=p_user_id FOR UPDATE;
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Сотрудник не найден' USING errcode='22023';
 END IF;
 SELECT active INTO was_active FROM public.profiles WHERE id=p_user_id FOR UPDATE;
 IF NOT FOUND THEN
  RAISE EXCEPTION 'Профиль сотрудника не найден' USING errcode='22023';
 END IF;
 had_lock := target.locked_permanently OR target.locked_until>now();

 IF p_action='unlock' AND NOT had_lock THEN
  RAISE EXCEPTION 'У сотрудника нет действующей блокировки' USING errcode='22023';
 END IF;
 IF p_action='activate' AND was_active AND NOT had_lock THEN
  RAISE EXCEPTION 'Учётная запись уже активна' USING errcode='22023';
 END IF;

 UPDATE public.app_users
    SET failed_logins=0,locked_until=NULL,
        locked_permanently=false,lock_started_at=NULL
    WHERE id=p_user_id;
 IF p_action='activate' THEN
  UPDATE public.profiles SET active=true WHERE id=p_user_id;
 END IF;
 UPDATE private.app_sessions
    SET revoked_at=now() WHERE user_id=p_user_id AND revoked_at IS NULL;

 INSERT INTO public.role_audit(actor_id,action,subject,detail)
 VALUES(actor,CASE WHEN p_action='activate'
     THEN 'security.account_reactivated' ELSE 'security.account_unlocked' END,
    p_user_id::text,
    jsonb_build_object('previous_active',was_active,
      'previous_failures',target.failed_logins,
      'previous_locked_until',target.locked_until,
      'previous_permanent',target.locked_permanently));
 RETURN jsonb_build_object('ok',true,'active',
   CASE WHEN p_action='activate' THEN true ELSE was_active END);
END;
$security$;

-- RPC exclusively invoked with server-side service role credentials;
-- own signed CRM session and role are validated inside the function.
REVOKE ALL ON FUNCTION public.local_account_security(text,text,uuid)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_account_security(text,text,uuid)
 TO service_role;
