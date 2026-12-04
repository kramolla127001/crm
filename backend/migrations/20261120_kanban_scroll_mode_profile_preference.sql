-- Already applied to Supabase CRM production as migration
-- kanban_scroll_mode_personal_profile_preference.
-- This recoverable, idempotent copy is kept in the source repository.
-- Login/password use the custom app_users table; this preference belongs
-- to public.profiles, is read through 'me', and may only be changed through
-- the validated CRM session's local_gateway operation.
alter table public.profiles
 add column if not exists kanban_scroll_mode text not null default 'columns';

do $profile_preference_constraint$
begin
 if not exists(select 1 from pg_constraint where conname='profiles_kanban_scroll_mode_check'
               and conrelid='public.profiles'::regclass) then
  alter table public.profiles add constraint profiles_kanban_scroll_mode_check
   check (kanban_scroll_mode in ('columns','page'));
 end if;
end
$profile_preference_constraint$;

do $profile_preference_gateway$
declare fn text;
begin
 fn:=pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure);
 if position('elsif p_op=''kanban_scroll_update''' in fn)>0 then
  return;
 end if;
 if position(' elsif p_op=''profiles'' then' in fn)=0 then
  raise exception 'CRM gateway changed; cannot add preference endpoint';
 end if;
 fn:=replace(fn,' elsif p_op=''profiles'' then',
 ' elsif p_op=''kanban_scroll_update'' then
  if coalesce(p_data->>''mode'','''') not in (''columns'',''page'') then
   raise exception ''Недопустимый режим прокрутки Kanban'' using errcode=''22023'';
  end if;
  update public.profiles set kanban_scroll_mode=p_data->>''mode'' where id=uid;
  if not found then raise exception ''Профиль не найден'' using errcode=''42501''; end if;
  return jsonb_build_object(''mode'',p_data->>''mode'');
 elsif p_op=''profiles'' then');
 execute fn;
end
$profile_preference_gateway$;
