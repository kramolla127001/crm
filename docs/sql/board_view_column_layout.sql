-- Layout settings are projections only; never used to authorize requests.
alter table private.crm_board_views add column column_order uuid[] not null default array[]::uuid[], add column hidden_columns uuid[] not null default array[]::uuid[];
alter table private.crm_board_shared_views add column column_order uuid[] not null default array[]::uuid[], add column hidden_columns uuid[] not null default array[]::uuid[];
create or replace function public.local_crm_board_view_layout(p_token text,p_board uuid,p_view uuid,p_shared boolean,p_revision bigint,p_order uuid[],p_hidden uuid[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_actor uuid; v_config bigint; v_old jsonb; v_new jsonb; v_revision bigint;
begin
 if p_shared is null or p_view is null or p_revision is null then raise exception 'Invalid view layout' using errcode='22023'; end if;
 if p_shared then
  select revision into v_config from private.e1_admin_state where singleton for update;
  v_actor:=private.e1_admin_guard(p_token,v_config);
 else
  perform 1 from private.e1_admin_state where singleton for share;
  v_actor:=private.local_actor(p_token);
  if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 perform 1 from private.crm_boards where id=p_board for update;
 if p_order is null or p_hidden is null or cardinality(p_order)>24 or cardinality(p_hidden)>24
 or array_position(p_order,null) is not null or array_position(p_hidden,null) is not null
 or cardinality(p_order)<>(select count(distinct x) from unnest(p_order) x)
 or cardinality(p_hidden)<>(select count(distinct x) from unnest(p_hidden) x)
 or exists(select 1 from unnest(p_order||p_hidden) x where not exists(select 1 from private.crm_board_columns c where c.board_id=p_board and c.id=x))
 or not exists(select 1 from private.crm_board_columns c where c.board_id=p_board and not(c.id=any(p_hidden)))
 then raise exception 'Invalid column layout' using errcode='22023'; end if;
 if p_shared then
  select to_jsonb(v),v.revision into v_old,v_revision from private.crm_board_shared_views v where v.id=p_view and v.board_id=p_board and v.active for update;
 else
  select to_jsonb(v),v.revision into v_old,v_revision from private.crm_board_views v where v.id=p_view and v.board_id=p_board and v.user_id=v_actor and v.active for update;
 end if;
 if v_old is null then raise exception 'View access denied' using errcode='42501'; end if;
 if v_revision is distinct from p_revision then raise exception 'View changed' using errcode='40001'; end if;
 if v_old->'column_order'=to_jsonb(p_order) and v_old->'hidden_columns'=to_jsonb(p_hidden) then
  return jsonb_build_object('id',p_view,'revision',v_revision::text,'column_order',p_order,'hidden_columns',p_hidden);
 end if;
 if p_shared then
  update private.crm_board_shared_views v set column_order=p_order,hidden_columns=p_hidden,revision=revision+1,updated_at=now() where id=p_view returning to_jsonb(v),v.revision into v_new,v_revision;
  perform private.e1_admin_record(v_actor,'board.shared_view.layout',p_view::text,v_old,v_new);
 else
  update private.crm_board_views v set column_order=p_order,hidden_columns=p_hidden,revision=revision+1,updated_at=now() where id=p_view returning v.revision into v_revision;
 end if;
 return jsonb_build_object('id',p_view,'revision',v_revision::text,'column_order',p_order,'hidden_columns',p_hidden);
end;
$$;
revoke all on function public.local_crm_board_view_layout(text,uuid,uuid,boolean,bigint,uuid[],uuid[]) from public,anon,authenticated;
grant execute on function public.local_crm_board_view_layout(text,uuid,uuid,boolean,bigint,uuid[],uuid[]) to service_role;
-- Read endpoints retain their previous shape with two additional fields.
create or replace function public.local_crm_board_views(p_token text,p_board uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_actor uuid; v_items jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_views where board_id=p_board and user_id=v_actor and active;
 return jsonb_build_object('items',v_items);
end;
$$;
create or replace function public.local_crm_board_shared_views(p_token text,p_board uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_actor uuid; v_items jsonb; v_manage boolean;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select exists(select 1 from private.e1_admin_state a join public.profiles p on p.id=a.owner_id and p.role='superuser' where a.singleton and a.owner_id=v_actor) into v_manage;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_shared_views where board_id=p_board and active;
 return jsonb_build_object('items',v_items,'can_manage',v_manage);
end;
$$;
