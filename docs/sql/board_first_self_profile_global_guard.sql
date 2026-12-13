-- Serialize own-profile mutations with the same configuration/actor guard
-- used by other global modules. Preserve existing password hashing, audit,
-- and owner/self-service semantics. No data changes at migration time.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_profile_update(text,jsonb)'::regprocedure) INTO STRICT def;
 anchor:=$old$uid:=private.local_actor(p_token);
 IF uid IS NULL THEN RAISE EXCEPTION 'Сессия истекла' USING errcode='28000'; END IF;
 IF NOT private.has_permission(uid,'profile.edit_self') THEN
  RAISE EXCEPTION 'Редактирование профиля запрещено настройками роли';
 END IF;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected profile permission guard'; END IF;
 def:=replace(def,anchor,$new$uid:=private.crm_global_mutation_actor(p_token,ARRAY['profile.edit_self']::text[]);$new$);
 anchor:=$old$SELECT login,telegram_id INTO previous_login,next_telegram_id
 FROM public.app_users WHERE id=uid FOR UPDATE;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected profile lock'; END IF;
 EXECUTE replace(def,anchor,$new$BEGIN
  SELECT login,telegram_id INTO previous_login,next_telegram_id
  FROM public.app_users WHERE id=uid FOR UPDATE NOWAIT;
 EXCEPTION WHEN lock_not_available THEN
  RAISE EXCEPTION 'Profile changed; refresh and retry' USING errcode='40001';
 END;$new$);
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO STRICT def;
 anchor:=$old$elsif p_op='change_password' then
  if not private.has_permission(uid,'profile.change_password') then
   raise exception 'Нет прав на изменение пароля' using errcode='42501';
  end if;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected password permission guard'; END IF;
 EXECUTE replace(def,anchor,$new$elsif p_op='change_password' then
  IF private.crm_global_mutation_actor(p_token,ARRAY['profile.change_password']::text[]) IS DISTINCT FROM uid THEN
   RAISE EXCEPTION 'Session changed' USING errcode='28000';
  END IF;
  BEGIN
   PERFORM 1 FROM public.app_users WHERE id=uid FOR UPDATE NOWAIT;
  EXCEPTION WHEN lock_not_available THEN
   RAISE EXCEPTION 'Account changed; refresh and retry' USING errcode='40001';
  END;$new$);
END;
$migration$;
