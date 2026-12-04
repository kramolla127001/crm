-- Photos attached to stage-specific CRM comments; stored in the private task-assets bucket.
-- No public Storage or table access. All writes and reads validate the custom CRM session.
alter table public.task_stage_comments
  drop constraint if exists task_stage_comments_body_check;
alter table public.task_stage_comments
  add constraint task_stage_comments_body_check check (length(body) <= 10000);

create table if not exists public.task_stage_comment_photos (
  id uuid primary key default gen_random_uuid(),
  comment_id uuid not null references public.task_stage_comments(id) on delete cascade,
  storage_path text not null unique,
  filename text not null check (length(filename) between 1 and 200),
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp','image/gif')),
  byte_size bigint not null check (byte_size between 1 and 15728640),
  created_at timestamptz not null default now()
);
create index if not exists task_stage_comment_photos_comment_idx
  on public.task_stage_comment_photos(comment_id, created_at, id);
alter table public.task_stage_comment_photos enable row level security;
revoke all on public.task_stage_comment_photos from public, anon, authenticated;
grant select, insert on public.task_stage_comment_photos to service_role;

-- Authorize an upload before the server generates a path. The caller never chooses
-- a bucket path or identity; the gateway generates random filenames server-side.
create or replace function public.local_stage_comment_photo_access(
  p_token text, p_task_id uuid, p_stage_id text
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_actor uuid;
begin
 v_actor := private.local_actor(p_token);
 if v_actor is null then
  raise exception 'Сессия истекла или недействительна' using errcode='28000';
 end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 if not private.can_view_task(p_task_id) or
    not private.has_permission(v_actor,'comments.view') or
    not private.has_permission(v_actor,'comments.write') then
  raise exception 'Недостаточно прав на комментарии этапа' using errcode='42501';
 end if;
 if not private.local_task_stage_exists(p_task_id,p_stage_id) then
  raise exception 'Этап не найден в этой заявке' using errcode='22023';
 end if;
 if not exists (select 1 from public.tasks t where t.id=p_task_id
   and t.status not in ('completed','cancelled')) then
  raise exception 'Заявка закрыта' using errcode='22023';
 end if;
 if exists(select 1 from private.task_delete_requests d where d.task_id=p_task_id) then
  raise exception 'Заявка удаляется' using errcode='40001';
 end if;
 return jsonb_build_object('actor_id',v_actor);
end;
$$;
revoke all on function public.local_stage_comment_photo_access(text,uuid,text) from public,anon,authenticated;
grant execute on function public.local_stage_comment_photo_access(text,uuid,text) to service_role;

create or replace function public.local_add_stage_comment_with_photos(
 p_token text, p_task_id uuid, p_stage_id text, p_body text, p_photos jsonb
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
 v_actor uuid;
 v_body text := btrim(coalesce(p_body,''));
 v_photos jsonb := coalesce(p_photos,'[]'::jsonb);
 v_count int;
 v_item jsonb;
 v_path text;
 v_name text;
 v_type text;
 v_size bigint;
 v_object record;
 v_row public.task_stage_comments%rowtype;
 v_prefix text;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Сессия истекла или недействительна' using errcode='28000'; end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 if not private.can_view_task(p_task_id) or
    not private.has_permission(v_actor,'comments.write') or
    not private.has_permission(v_actor,'comments.view') then
  raise exception 'Недостаточно прав на комментарии этапа' using errcode='42501';
 end if;
 if not private.local_task_stage_exists(p_task_id,p_stage_id) then
  raise exception 'Этап не найден в этой заявке' using errcode='22023';
 end if;
 if not exists(select 1 from public.tasks t where t.id=p_task_id and t.status not in ('completed','cancelled')) then
  raise exception 'Заявка закрыта' using errcode='22023';
 end if;
 if exists(select 1 from private.task_delete_requests d where d.task_id=p_task_id) then
  raise exception 'Заявка удаляется' using errcode='40001';
 end if;
 if jsonb_typeof(v_photos)<>'array' then
  raise exception 'Некорректный список фотографий' using errcode='22023';
 end if;
 v_count:=jsonb_array_length(v_photos);
 if v_count>15 then raise exception 'К комментарию можно приложить не более 15 фотографий' using errcode='22023'; end if;
 if length(v_body)>10000 or (v_body='' and v_count=0) then
  raise exception 'Добавьте текст комментария или фотографию (не более 10000 символов)' using errcode='22023';
 end if;
 v_prefix:=p_task_id::text||'/comments-'||v_actor::text||'/';
 -- Validate every attachment BEFORE inserting a comment; failures are atomic.
 for v_item in select value from jsonb_array_elements(v_photos) loop
  if jsonb_typeof(v_item)<>'object' then raise exception 'Некорректная фотография' using errcode='22023'; end if;
  v_path:=v_item->>'storage_path';
  v_name:=v_item->>'filename';
  v_type:=v_item->>'mime_type';
  if v_path is null or left(v_path,length(v_prefix))<>v_prefix
      or v_path !~ ('^'||replace(v_prefix,'-','-')||'[0-9a-f-]{36}\\.(jpg|png|webp|gif)$') then
   raise exception 'Файл не принадлежит отправителю' using errcode='42501';
  end if;
  if v_name is null or length(v_name) not between 1 and 200 then
   raise exception 'Некорректное имя файла' using errcode='22023';
  end if;
  if v_type not in ('image/jpeg','image/png','image/webp','image/gif') then
   raise exception 'Неподдерживаемый формат изображения' using errcode='22023';
  end if;
  if exists(select 1 from public.task_stage_comment_photos existing where existing.storage_path=v_path) then
   raise exception 'Фотография уже приложена к комментарию' using errcode='23505';
  end if;
  select o.metadata->>'mimetype' as mime, (o.metadata->>'size')::bigint as bytes
   into v_object from storage.objects o
   where o.bucket_id='task-assets' and o.name=v_path;
  if not found or v_object.mime is distinct from v_type or
     v_object.bytes is null or v_object.bytes<1 or v_object.bytes>15728640 then
    raise exception 'Файл не найден или превышен лимит 15 МБ' using errcode='22023';
  end if;
 end loop;
 insert into public.task_stage_comments(task_id,stage_id,author_id,body)
 values (p_task_id,p_stage_id,v_actor,v_body) returning * into v_row;
 for v_item in select value from jsonb_array_elements(v_photos) loop
  v_path:=v_item->>'storage_path';
  select (o.metadata->>'size')::bigint into v_size from storage.objects o
   where o.bucket_id='task-assets' and o.name=v_path;
  insert into public.task_stage_comment_photos(comment_id,storage_path,filename,mime_type,byte_size)
   values(v_row.id,v_path,v_item->>'filename',v_item->>'mime_type',v_size);
 end loop;
 return jsonb_build_object(
  'id',v_row.id,'task_id',v_row.task_id,'stage_id',v_row.stage_id,
  'author_id',v_row.author_id,'body',v_row.body,'created_at',v_row.created_at,
  'photos',coalesce((select jsonb_agg(jsonb_build_object(
     'id',p.id,'storage_path',p.storage_path,'filename',p.filename,
     'mime_type',p.mime_type,'byte_size',p.byte_size) order by p.created_at,p.id)
    from public.task_stage_comment_photos p where p.comment_id=v_row.id),'[]'::jsonb)
 );
end;
$$;
revoke all on function public.local_add_stage_comment_with_photos(text,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.local_add_stage_comment_with_photos(text,uuid,text,text,jsonb) to service_role;

create or replace function public.local_comment_photo_url_allowed(
 p_token text, p_path text
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_actor uuid;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Сессия истекла или недействительна' using errcode='28000'; end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 return jsonb_build_object('ok',exists(
  select 1 from public.task_stage_comment_photos photo
  join public.task_stage_comments comment on comment.id=photo.comment_id
  where photo.storage_path=p_path and private.can_view_task(comment.task_id)
    and private.has_permission(v_actor,'comments.view')
 ));
end;
$$;
revoke all on function public.local_comment_photo_url_allowed(text,text) from public,anon,authenticated;
grant execute on function public.local_comment_photo_url_allowed(text,text) to service_role;

-- The existing stage-comment read endpoint now includes private photo metadata
-- (NOT signed URLs). Clients request each short-lived URL with their CRM session.
create or replace function public.local_list_stage_comments(
 p_token text, p_task_id uuid
) returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_actor uuid; v_result jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Сессия истекла или недействительна' using errcode='28000'; end if;
 perform set_config('request.jwt.claim.sub',v_actor::text,true);
 if not private.can_view_task(p_task_id) or not private.has_permission(v_actor,'comments.view') then
  raise exception 'Недостаточно прав для просмотра комментариев' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',c.id,'task_id',c.task_id,'stage_id',c.stage_id,
  'author_id',c.author_id,'body',c.body,'created_at',c.created_at,
  'photos',coalesce((select jsonb_agg(jsonb_build_object(
   'id',p.id,'storage_path',p.storage_path,'filename',p.filename,
   'mime_type',p.mime_type,'byte_size',p.byte_size) order by p.created_at,p.id)
   from public.task_stage_comment_photos p where p.comment_id=c.id),'[]'::jsonb)
 ) order by c.created_at,c.id),'[]'::jsonb) into v_result
 from public.task_stage_comments c where c.task_id=p_task_id;
 return v_result;
end;
$$;
revoke all on function public.local_list_stage_comments(text,uuid) from public,anon,authenticated;
grant execute on function public.local_list_stage_comments(text,uuid) to service_role;
