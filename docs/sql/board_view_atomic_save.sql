-- Save metadata and column layout in one transaction using existing authorization,
-- limits, optimistic revisions and audit operations.
create or replace function public.local_crm_board_view_save_complete(
 p_token text,p_board uuid,p_view uuid,p_revision bigint,p_name text,p_search text,
 p_terminal boolean,p_fields text[],p_shared boolean,p_order uuid[],p_hidden uuid[])
returns jsonb language plpgsql security invoker set search_path to '' as $$
declare v_saved jsonb; v_layout jsonb;
begin
 if p_shared is null then raise exception 'Invalid view scope' using errcode='22023'; end if;
 if p_shared then
  v_saved:=public.local_crm_board_shared_view_save(p_token,p_board,p_view,p_revision,p_name,p_search,p_terminal,p_fields);
 else
  v_saved:=public.local_crm_board_view_save(p_token,p_board,p_view,p_revision,p_name,p_search,p_terminal,p_fields);
 end if;
 v_layout:=public.local_crm_board_view_layout(p_token,p_board,(v_saved->>'id')::uuid,p_shared,(v_saved->>'revision')::bigint,p_order,p_hidden);
 return v_saved||v_layout;
end;
$$;
revoke all on function public.local_crm_board_view_save_complete(text,uuid,uuid,bigint,text,text,boolean,text[],boolean,uuid[],uuid[]) from public,anon,authenticated;
grant execute on function public.local_crm_board_view_save_complete(text,uuid,uuid,bigint,text,text,boolean,text[],boolean,uuid[],uuid[]) to service_role;
