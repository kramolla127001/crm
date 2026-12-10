create or replace function public.local_crm_primary_board_context(p_token text,p_version uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_graph jsonb; v_board uuid; v_latest uuid;
begin
 v_graph:=public.local_crm_process_editor_get(p_token,p_version);
 select board_id into v_board from private.crm_primary_boards where process_id=(v_graph->>'process_id')::uuid;
 if not found then raise exception 'Primary board unavailable' using errcode='55000'; end if;
 select id into v_latest from private.crm_process_versions where process_id=(v_graph->>'process_id')::uuid and published_at is not null order by version_no desc limit 1;
 return jsonb_build_object('board',private.crm_board_config(v_board),'latest_version_id',v_latest,'configuration_revision',v_graph->>'configuration_revision');
end;
$$;
revoke all on function public.local_crm_primary_board_context(text,uuid) from public,anon,authenticated;
grant execute on function public.local_crm_primary_board_context(text,uuid) to service_role;
