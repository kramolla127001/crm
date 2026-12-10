create table private.crm_board_view_assignments (
 id uuid primary key default gen_random_uuid(),
 board_id uuid not null references private.crm_boards(id) on delete cascade,
 view_id uuid not null references private.crm_board_shared_views(id) on delete cascade,
 employee_id uuid references public.profiles(id) on delete cascade,
 team_id uuid references private.e1_teams(id) on delete cascade,
 role_slug text references public.app_roles(slug) on delete cascade,
 priority integer not null default 100 check(priority between 0 and 10000),
 check(num_nonnulls(employee_id,team_id,role_slug)=1)
);
create unique index crm_view_assignment_employee on private.crm_board_view_assignments(board_id,employee_id) where employee_id is not null;
create unique index crm_view_assignment_team on private.crm_board_view_assignments(board_id,team_id) where team_id is not null;
create unique index crm_view_assignment_role on private.crm_board_view_assignments(board_id,role_slug) where role_slug is not null;
alter table private.crm_board_view_assignments enable row level security;
revoke all on private.crm_board_view_assignments from public,anon,authenticated,service_role;

create or replace function public.local_crm_board_effective_view(p_token text,p_board uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_actor uuid; v_view jsonb; v_source text;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select jsonb_build_object('id',v.id,'name',v.name,'search',v.search,'terminal',v.terminal,'card_fields',v.card_fields,'column_order',v.column_order,'hidden_columns',v.hidden_columns,'revision',v.revision::text,'is_default',true)
 into v_view from private.crm_board_views v where v.board_id=p_board and v.user_id=v_actor and v.active and v.is_default;
 if v_view is not null then return jsonb_build_object('source','personal','view',v_view); end if;
 select jsonb_build_object('id',v.id,'name',v.name,'search',v.search,'terminal',v.terminal,'card_fields',v.card_fields,'column_order',v.column_order,'hidden_columns',v.hidden_columns,'revision',v.revision::text),
 case when a.employee_id is not null then 'employee' when a.team_id is not null then 'team' else 'role' end
 into v_view,v_source
 from private.crm_board_view_assignments a
 join private.crm_board_shared_views v on v.id=a.view_id and v.board_id=a.board_id and v.active
 where a.board_id=p_board and (
 a.employee_id=v_actor or
 exists(select 1 from private.e1_team_members m join private.e1_teams t on t.id=m.team_id and t.active where m.user_id=v_actor and m.active and m.team_id=a.team_id)
 or exists(select 1 from public.profiles p join public.app_roles r on r.slug=p.role and r.active where p.id=v_actor and p.active and p.role=a.role_slug))
 order by case when a.employee_id is not null then 1 when a.team_id is not null then 2 else 3 end,a.priority,a.id limit 1;
 return jsonb_build_object('source',coalesce(v_source,'standard'),'view',v_view);
end;
$$;
revoke all on function public.local_crm_board_effective_view(text,uuid) from public,anon,authenticated;
grant execute on function public.local_crm_board_effective_view(text,uuid) to service_role;

create or replace function public.local_crm_board_view_assignment_set(p_token text,p_board uuid,p_revision bigint,p_view uuid,p_employee uuid,p_team uuid,p_role text,p_priority integer)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_actor uuid; v_old jsonb; v_new jsonb; v_id uuid; v_revision bigint;
begin
 v_actor:=private.e1_admin_guard(p_token,p_revision);
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 if num_nonnulls(p_employee,p_team,p_role)<>1 or p_priority is null or p_priority not between 0 and 10000 then raise exception 'Invalid assignment' using errcode='22023'; end if;
 if p_view is not null then
  if not exists(select 1 from private.crm_board_shared_views where id=p_view and board_id=p_board and active) then raise exception 'Shared view unavailable' using errcode='22023'; end if;
  if p_employee is not null and not exists(select 1 from public.profiles where id=p_employee and active) then raise exception 'Employee unavailable' using errcode='22023'; end if;
  if p_team is not null and not exists(select 1 from private.e1_teams where id=p_team and active) then raise exception 'Team unavailable' using errcode='22023'; end if;
  if p_role is not null and not exists(select 1 from public.app_roles where slug=p_role and active) then raise exception 'Role unavailable' using errcode='22023'; end if;
 end if;
 select a.id,to_jsonb(a) into v_id,v_old from private.crm_board_view_assignments a where a.board_id=p_board and (a.employee_id=p_employee or a.team_id=p_team or a.role_slug=p_role) for update;
 if p_view is null then
  if v_id is null then return jsonb_build_object('configuration_revision',p_revision::text,'assignment',null); end if;
  delete from private.crm_board_view_assignments where id=v_id;
 elsif v_id is null then
  insert into private.crm_board_view_assignments(board_id,view_id,employee_id,team_id,role_slug,priority) values(p_board,p_view,p_employee,p_team,p_role,p_priority) returning id into v_id;
 else
  update private.crm_board_view_assignments set view_id=p_view,priority=p_priority where id=v_id;
 end if;
 select to_jsonb(a) into v_new from private.crm_board_view_assignments a where a.id=v_id;
 v_revision:=private.e1_admin_record(v_actor,'board.view.assignment',v_id::text,coalesce(v_old,'null'::jsonb),coalesce(v_new,'null'::jsonb));
 return jsonb_build_object('configuration_revision',v_revision::text,'assignment',v_new);
end;
$$;
revoke all on function public.local_crm_board_view_assignment_set(text,uuid,bigint,uuid,uuid,uuid,text,integer) from public,anon,authenticated;
grant execute on function public.local_crm_board_view_assignment_set(text,uuid,bigint,uuid,uuid,uuid,text,integer) to service_role;
