create table private.config_boards (
 id uuid primary key default gen_random_uuid(),
 name text not null check(length(btrim(name)) between 1 and 100),
 stages jsonb not null,
 revision integer not null default 1
);
create table private.board_requests (
 id uuid primary key default gen_random_uuid(),
 board_id uuid not null references private.config_boards,
 title text not null check(length(btrim(title)) between 1 and 200),
 stage_id uuid not null,
 version integer not null default 1,
 created_at timestamptz not null default now()
);
create index board_requests_board on private.board_requests(board_id,created_at);
create table private.board_history (
 id bigint generated always as identity primary key,
 board_id uuid not null references private.config_boards,
 request_id uuid references private.board_requests,
 actor uuid,
 action text not null,
 detail jsonb not null,
 created_at timestamptz not null default now()
);
alter table private.config_boards enable row level security;
alter table private.board_requests enable row level security;
alter table private.board_history enable row level security;
revoke all on private.config_boards,private.board_requests,private.board_history from public,anon,authenticated;

create function private.board_default_stages() returns jsonb language sql volatile set search_path='' as $$
 with stages as (select gen_random_uuid() id, name, n from unnest(array['Новая','В работе','На согласовании','Готово']) with ordinality s(name,n)),
 links as (select *,lead(id) over(order by n) destination from stages)
 select jsonb_agg(jsonb_build_object('id',id,'name',name,'color',(array['slate','blue','violet','teal'])[n],
 'next',case when destination is null then '[]'::jsonb else jsonb_build_array(destination) end) order by n) from links;
$$;
insert into private.config_boards(name,stages) values('Внутренние запросы',private.board_default_stages());

create function private.validate_board_stages(stages jsonb) returns void language plpgsql set search_path='' as $$
declare stage jsonb; ids uuid[]; reachable_count int;
begin
 if jsonb_typeof(stages) is distinct from 'array' or jsonb_array_length(stages) not between 2 and 32 then
  raise exception 'В воронке должно быть от 2 до 32 этапов';
 end if;
 select array_agg(distinct (s->>'id')::uuid) into ids from jsonb_array_elements(stages) s;
 if cardinality(ids)<>jsonb_array_length(stages) then raise exception 'Этапы должны иметь разные идентификаторы'; end if;
 for stage in select value from jsonb_array_elements(stages) loop
  if coalesce(stage->>'id','')<>coalesce(((stage->>'id')::uuid)::text,'?')
   or coalesce(length(btrim(stage->>'name')),0) not between 1 and 80
   or coalesce(stage->>'color','') not in ('slate','blue','teal','violet','steel')
   or jsonb_typeof(stage->'next') is distinct from 'array' then raise exception 'Проверьте название, цвет и идентификатор этапа'; end if;
  if exists(select from jsonb_array_elements_text(stage->'next') n where n is null or not(n=any(ids::text[])) or n=stage->>'id')
   then raise exception 'Проверьте разрешённые переходы'; end if;
 end loop;
 with recursive reachable(id) as (select stages->0->>'id' union
  select n from reachable r join jsonb_array_elements(stages) s on s->>'id'=r.id cross join lateral jsonb_array_elements_text(s->'next') n)
 select count(*) into reachable_count from reachable;
 if reachable_count<>cardinality(ids) then raise exception 'Каждый этап должен быть доступен из начального'; end if;
 with recursive finishable(id) as (select s->>'id' from jsonb_array_elements(stages) s where s->'next'='[]'::jsonb union
  select s->>'id' from finishable f join jsonb_array_elements(stages) s on (s->'next') ? f.id)
 select count(*) into reachable_count from finishable;
 if reachable_count<>cardinality(ids) then raise exception 'Из каждого этапа нужен путь к завершению'; end if;
end $$;

create function public.local_board_action(p_token text,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=private.local_actor(p_token); b private.config_boards; r private.board_requests; dest uuid; previous uuid; new_stages jsonb; label text;
begin
 if actor is null then raise exception 'Сессия истекла' using errcode='28000'; end if;
 if private.user_role(actor) is distinct from 'superuser' then raise exception 'Нет доступа к пилотным доскам' using errcode='42501'; end if;
 if p_action='board_list' then
  return (select coalesce(jsonb_agg(to_jsonb(x) order by x.name,x.id),'[]') from private.config_boards x);
 end if;
 if p_action='board_create' then
  label:=btrim(p_data->>'name');
  if coalesce(length(label),0) not between 1 and 100 then raise exception 'Введите название воронки'; end if;
  insert into private.config_boards(name,stages) values(label,private.board_default_stages()) returning * into b;
  insert into private.board_history(board_id,actor,action,detail) values(b.id,actor,p_action,to_jsonb(b));
  return to_jsonb(b);
 end if;
 if p_action='board_requests' then
  return (select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at,x.id),'[]') from private.board_requests x where x.board_id=(p_data->>'board_id')::uuid);
 end if;
 select * into strict b from private.config_boards where id=(p_data->>'board_id')::uuid for update;
 if p_action='board_publish' then
  if b.revision is distinct from (p_data->>'revision')::int then raise exception 'Настройки изменились. Обновите доску'; end if;
  new_stages:=p_data->'stages'; perform private.validate_board_stages(new_stages);
  if exists(select from private.board_requests x where x.board_id=b.id and not exists(select from jsonb_array_elements(new_stages) s where s->>'id'=x.stage_id::text))
   then raise exception 'Сначала перенесите заявки с удаляемого этапа'; end if;
  update private.config_boards set name=btrim(p_data->>'name'),stages=new_stages,revision=revision+1 where id=b.id;
  insert into private.board_history(board_id,actor,action,detail) values(b.id,actor,p_action,jsonb_build_object('before',to_jsonb(b),'after',p_data));
 elsif p_action='board_add_request' then
  insert into private.board_requests(board_id,title,stage_id) values(b.id,btrim(p_data->>'title'),(b.stages->0->>'id')::uuid) returning * into r;
  insert into private.board_history(board_id,request_id,actor,action,detail) values(b.id,r.id,actor,p_action,to_jsonb(r));
 elsif p_action='board_move' then
  select * into strict r from private.board_requests where id=(p_data->>'id')::uuid and board_id=b.id for update;
  if r.version is distinct from (p_data->>'version')::int then raise exception 'Заявка уже изменилась. Обновите доску'; end if;
  dest:=(p_data->>'stage_id')::uuid; previous:=r.stage_id;
  if not exists(select from jsonb_array_elements(b.stages) s where s->>'id'=previous::text and (s->'next') ? dest::text)
   then raise exception 'Переход между этими этапами запрещён'; end if;
  update private.board_requests set stage_id=dest,version=version+1 where id=r.id;
  insert into private.board_history(board_id,request_id,actor,action,detail) values(b.id,r.id,actor,p_action,jsonb_build_object('from',previous,'to',dest));
 else raise exception 'Неизвестная операция'; end if;
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.local_board_action(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.local_board_action(text,text,jsonb) to service_role;
