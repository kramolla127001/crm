
-- Custom-account session based deletion, default-deny for every role except Superuser.
insert into public.app_permissions(key,label,group_name)
values ('tasks.delete','Безвозвратно удалять заявки','Заявки')
on conflict (key) do nothing;

create table if not exists private.task_delete_requests(
 task_id uuid primary key references public.tasks(id) on delete cascade,
 delete_token uuid not null default gen_random_uuid(),
 requested_by uuid not null references public.profiles(id),
 requested_at timestamptz not null default now()
);
alter table private.task_delete_requests enable row level security;
revoke all on private.task_delete_requests from public, anon, authenticated;

create or replace function private.task_delete_prepare(p_task_id uuid)
returns jsonb language plpgsql security invoker set search_path=''
as $task_prepare$
declare
 actor uuid := auth.uid();
 task_no bigint;
 req private.task_delete_requests%rowtype;
begin
 if actor is null or not private.has_permission(actor,'tasks.delete') then
  raise exception 'Нет прав на удаление заявки' using errcode='42501';
 end if;
 select number into task_no from public.tasks where id=p_task_id for update;
 if not found then raise exception 'Заявка уже удалена или не найдена' using errcode='22023'; end if;
 if not private.can_view_task(p_task_id) then
  raise exception 'Заявка недоступна' using errcode='42501';
 end if;
 select * into req from private.task_delete_requests where task_id=p_task_id for update;
 if found then
  if req.requested_by is distinct from actor then
   raise exception 'Удаление этой заявки уже выполняется другим сотрудником' using errcode='40001';
  end if;
 else
  insert into private.task_delete_requests(task_id,requested_by)
  values(p_task_id,actor) returning * into req;
 end if;
 return jsonb_build_object('token',req.delete_token,'number',task_no);
end $task_prepare$;

create or replace function private.task_delete_paths(p_task_id uuid,p_delete_token uuid)
returns jsonb language plpgsql security invoker set search_path=''
as $task_paths$
declare
 actor uuid := auth.uid();
 paths jsonb;
begin
 if actor is null or not private.has_permission(actor,'tasks.delete') then
  raise exception 'Нет прав на удаление заявки' using errcode='42501';
 end if;
 if not exists(select 1 from private.task_delete_requests r
  where r.task_id=p_task_id and r.delete_token=p_delete_token
  and r.requested_by=actor) then
  raise exception 'Неверное подтверждение удаления' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(o.name),'[]'::jsonb) into paths
 from (select name from storage.objects
       where bucket_id='task-assets' and name like (p_task_id::text||'/%')
       order by name limit 400) o;
 return jsonb_build_object('paths',paths);
end $task_paths$;

create or replace function private.task_delete_finalize(p_task_id uuid,p_delete_token uuid)
returns jsonb language plpgsql security invoker set search_path=''
as $task_finalize$
declare
 actor uuid := auth.uid();
 task_no bigint;
begin
 if actor is null or not private.has_permission(actor,'tasks.delete') then
  raise exception 'Нет прав на удаление заявки' using errcode='42501';
 end if;
 select number into task_no from public.tasks where id=p_task_id for update;
 if not found then raise exception 'Заявка уже удалена или не найдена' using errcode='22023'; end if;
 if not exists(select 1 from private.task_delete_requests r
  where r.task_id=p_task_id and r.delete_token=p_delete_token and r.requested_by=actor) then
  raise exception 'Неверное подтверждение удаления' using errcode='42501';
 end if;
 if exists(select 1 from storage.objects
  where bucket_id='task-assets' and name like (p_task_id::text||'/%')) then
  raise exception 'Сначала завершите удаление файлов заявки' using errcode='40001';
 end if;
 -- Break current_version_id -> asset_versions -> asset_slots circular references.
 delete from public.review_rejections where task_id=p_task_id;
 update public.asset_slots set current_version_id=null
 where task_id=p_task_id and current_version_id is not null;
 delete from public.asset_versions where slot_id in
  (select id from public.asset_slots where task_id=p_task_id);
 delete from public.asset_slots where task_id=p_task_id;
 delete from public.task_stage_comments where task_id=p_task_id;
 delete from public.task_comments where task_id=p_task_id;
 delete from public.task_events where task_id=p_task_id;
 delete from public.test_results where task_id=p_task_id;
 delete from public.design_submissions where task_id=p_task_id;
 delete from public.tasks where id=p_task_id;
 if not found then
  raise exception 'Не удалось завершить удаление заявки' using errcode='40001';
 end if;
 return jsonb_build_object('ok',true,'number',task_no);
end $task_finalize$;

revoke all on function private.task_delete_prepare(uuid) from public,anon,authenticated;
revoke all on function private.task_delete_paths(uuid,uuid) from public,anon,authenticated;
revoke all on function private.task_delete_finalize(uuid,uuid) from public,anon,authenticated;
