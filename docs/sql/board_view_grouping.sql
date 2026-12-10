alter table private.crm_board_views add column group_by text not null default 'none' check(group_by in ('none','process','priority'));
alter table private.crm_board_shared_views add column group_by text not null default 'none' check(group_by in ('none','process','priority'));
CREATE OR REPLACE FUNCTION public.local_crm_board_effective_view(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_view jsonb; v_source text;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select jsonb_build_object('id',v.id,'name',v.name,'search',v.search,'terminal',v.terminal,'card_fields',v.card_fields,'column_order',v.column_order,'hidden_columns',v.hidden_columns,'group_by',v.group_by,'revision',v.revision::text,'is_default',true)
 into v_view from private.crm_board_views v where v.board_id=p_board and v.user_id=v_actor and v.active and v.is_default;
 if v_view is not null then return jsonb_build_object('source','personal','view',v_view); end if;
 select jsonb_build_object('id',v.id,'name',v.name,'search',v.search,'terminal',v.terminal,'card_fields',v.card_fields,'column_order',v.column_order,'hidden_columns',v.hidden_columns,'group_by',v.group_by,'revision',v.revision::text),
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
$function$;
CREATE OR REPLACE FUNCTION public.local_crm_board_shared_views(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_items jsonb; v_manage boolean;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select exists(select 1 from private.e1_admin_state a join public.profiles p on p.id=a.owner_id and p.role='superuser' where a.singleton and a.owner_id=v_actor) into v_manage;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns,'group_by',group_by) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_shared_views where board_id=p_board and active;
 return jsonb_build_object('items',v_items,'can_manage',v_manage);
end;
$function$;
CREATE OR REPLACE FUNCTION public.local_crm_board_views(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_items jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns,'group_by',group_by,'is_default',is_default) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_views where board_id=p_board and user_id=v_actor and active;
 return jsonb_build_object('items',v_items);
end;
$function$;
-- Preserve the existing save signature for older clients.
create or replace function public.local_crm_board_view_save_grouped(
 p_token text,p_board uuid,p_view uuid,p_revision bigint,p_name text,p_search text,
 p_terminal boolean,p_fields text[],p_shared boolean,p_order uuid[],p_hidden uuid[],p_group text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_saved jsonb; v_actor uuid; v_id uuid; v_old jsonb; v_new jsonb;
begin
 if p_group is null or p_group not in ('none','process','priority') then raise exception 'Invalid grouping' using errcode='22023'; end if;
 v_saved:=public.local_crm_board_view_save_complete(p_token,p_board,p_view,p_revision,p_name,p_search,p_terminal,p_fields,p_shared,p_order,p_hidden);
 v_actor:=private.local_actor(p_token);
 v_id:=(v_saved->>'id')::uuid;
 if p_shared then
  select to_jsonb(v) into strict v_old from private.crm_board_shared_views v where v.id=v_id and v.board_id=p_board and v.active for update;
  if v_old->>'group_by' is distinct from p_group then
   update private.crm_board_shared_views v set group_by=p_group,revision=revision+1,updated_at=now() where id=v_id returning to_jsonb(v) into v_new;
   perform private.e1_admin_record(v_actor,'board.shared_view.grouping',v_id::text,v_old,v_new);
  else v_new:=v_old; end if;
 else
  select to_jsonb(v) into strict v_old from private.crm_board_views v where v.id=v_id and v.board_id=p_board and v.user_id=v_actor and v.active for update;
  if v_old->>'group_by' is distinct from p_group then
   update private.crm_board_views v set group_by=p_group,revision=revision+1,updated_at=now() where id=v_id returning to_jsonb(v) into v_new;
  else v_new:=v_old; end if;
 end if;
 return v_saved||jsonb_build_object('group_by',v_new->>'group_by','revision',v_new->>'revision','is_default',coalesce((v_new->>'is_default')::boolean,false));
end;
$$;
revoke all on function public.local_crm_board_view_save_grouped(text,uuid,uuid,bigint,text,text,boolean,text[],boolean,uuid[],uuid[],text) from public,anon,authenticated;
grant execute on function public.local_crm_board_view_save_grouped(text,uuid,uuid,bigint,text,text,boolean,text[],boolean,uuid[],uuid[],text) to service_role;
