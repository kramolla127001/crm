-- One personal default per user and board. Archiving never leaves a visible default.
alter table private.crm_board_views add column is_default boolean not null default false;
create unique index crm_board_views_one_default on private.crm_board_views(board_id,user_id) where active and is_default;
create or replace function public.local_crm_board_view_default(p_token text,p_board uuid,p_view uuid,p_revision bigint)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_actor uuid; v_row private.crm_board_views%rowtype;
begin
 perform 1 from private.e1_admin_state where singleton for share;
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 perform 1 from private.crm_boards where id=p_board for update;
 if p_view is not null then
  select * into v_row from private.crm_board_views where id=p_view and board_id=p_board and user_id=v_actor and active for update;
  if not found then raise exception 'View access denied' using errcode='42501'; end if;
  if v_row.revision is distinct from p_revision then raise exception 'View changed' using errcode='40001'; end if;
 elsif p_revision is not null then raise exception 'Invalid default' using errcode='22023'; end if;
 update private.crm_board_views set is_default=false,revision=revision+1,updated_at=now() where board_id=p_board and user_id=v_actor and active and is_default and id is distinct from p_view;
 if p_view is not null then
  update private.crm_board_views set is_default=true,revision=revision+1,updated_at=now() where id=p_view and not is_default;
 end if;
 return jsonb_build_object('default_view_id',p_view);
end;
$$;
revoke all on function public.local_crm_board_view_default(text,uuid,uuid,bigint) from public,anon,authenticated;
grant execute on function public.local_crm_board_view_default(text,uuid,uuid,bigint) to service_role;
create or replace function public.local_crm_board_views(p_token text,p_board uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_actor uuid; v_items jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns,'is_default',is_default) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_views where board_id=p_board and user_id=v_actor and active;
 return jsonb_build_object('items',v_items);
end;
$$;
