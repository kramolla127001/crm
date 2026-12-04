
-- Stage discussions are deliberately independent of global task_comments and task_events.
-- Stage IDs identify one visit to a status, including repeated review/rework cycles.
create table if not exists public.task_stage_comments (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  stage_id text not null check (length(stage_id) between 3 and 120),
  author_id uuid not null references public.profiles(id),
  body text not null check (length(btrim(body)) between 1 and 10000),
  created_at timestamptz not null default now()
);
create index if not exists task_stage_comments_task_stage_date_idx
  on public.task_stage_comments(task_id, stage_id, created_at, id);

alter table public.task_stage_comments enable row level security;
revoke all on public.task_stage_comments from public, anon, authenticated;
grant select, insert on public.task_stage_comments to service_role;

-- Verify that the supplied identifier represents an actual visit in this task.
-- Do not let clients create arbitrary conversations by inventing stage IDs.
create or replace function private.local_task_stage_exists(
 p_task_id uuid, p_stage_id text
) returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_id bigint;
  v_status text;
begin
 if p_stage_id is null or length(p_stage_id)>120 then return false; end if;
 if p_stage_id ~ '^entered:[0-9]{1,18}:[a-z_]{2,32}$' then
   v_id := split_part(p_stage_id, ':', 2)::bigint;
   v_status := split_part(p_stage_id, ':', 3);
   return exists (
     select 1 from public.task_events e
      where e.task_id = p_task_id and e.id = v_id
        and e.details #>> '{after,status}' = v_status
        and (e.details #>> '{before,status}') is distinct from v_status
   );
 elsif p_stage_id ~ '^[0-9]{1,18}:to_do$' then
   v_id := split_part(p_stage_id, ':', 1)::bigint;
   return exists (
     select 1 from public.task_events e
     where e.task_id = p_task_id and e.id = v_id and e.action = 'created'
   );
 elsif p_stage_id ~ '^current:[a-z_]{2,32}$' then
   v_status := split_part(p_stage_id, ':', 2);
   return exists (
     select 1 from public.tasks t
     where t.id = p_task_id and t.status = v_status
   );
 end if;
 return false;
end;
$$;
revoke all on function private.local_task_stage_exists(uuid,text) from public,anon,authenticated;
grant execute on function private.local_task_stage_exists(uuid,text) to service_role;

create or replace function public.local_list_stage_comments(
 p_token text, p_task_id uuid
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
 v_actor uuid;
 v_result jsonb;
begin
 v_actor := private.local_actor(p_token);
 if v_actor is null then
   raise exception 'Сессия истекла или недействительна' using errcode='28000';
 end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 if not private.can_view_task(p_task_id) or
    not private.has_permission(v_actor,'comments.view') then
   raise exception 'Недостаточно прав для просмотра комментариев' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'id',c.id, 'task_id',c.task_id, 'stage_id',c.stage_id,
   'author_id',c.author_id, 'body',c.body, 'created_at',c.created_at
 ) order by c.created_at,c.id),'[]'::jsonb)
 into v_result
 from public.task_stage_comments c where c.task_id=p_task_id;
 return v_result;
end;
$$;
revoke all on function public.local_list_stage_comments(text,uuid) from public,anon,authenticated;
grant execute on function public.local_list_stage_comments(text,uuid) to service_role;

create or replace function public.local_add_stage_comment(
 p_token text, p_task_id uuid, p_stage_id text, p_body text
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
 v_actor uuid;
 v_row public.task_stage_comments%rowtype;
begin
 v_actor := private.local_actor(p_token);
 if v_actor is null then
   raise exception 'Сессия истекла или недействительна' using errcode='28000';
 end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 if not private.can_view_task(p_task_id) or
    not private.has_permission(v_actor,'comments.write') or
    not private.has_permission(v_actor,'comments.view') then
   raise exception 'Недостаточно прав на комментарии этапа' using errcode='42501';
 end if;
 if not exists (
  select 1 from public.tasks t
  where t.id=p_task_id and t.status not in ('completed','cancelled')
 ) then
   raise exception 'Заявка закрыта' using errcode='22023';
 end if;
 if not private.local_task_stage_exists(p_task_id,p_stage_id) then
   raise exception 'Этап не найден в этой заявке' using errcode='22023';
 end if;
 if p_body is null or length(btrim(p_body)) not between 1 and 10000 then
   raise exception 'Комментарий должен содержать от 1 до 10000 символов' using errcode='22023';
 end if;
 insert into public.task_stage_comments(task_id,stage_id,author_id,body)
 values(p_task_id,p_stage_id,v_actor,btrim(p_body))
 returning * into v_row;
 return jsonb_build_object(
  'id',v_row.id, 'task_id',v_row.task_id, 'stage_id',v_row.stage_id,
  'author_id',v_row.author_id,'body',v_row.body,'created_at',v_row.created_at
 );
end;
$$;
revoke all on function public.local_add_stage_comment(text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.local_add_stage_comment(text,uuid,text,text) to service_role;
