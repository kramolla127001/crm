create or replace function public.local_crm_primary_board_publish(p_token text,p_expected_revision bigint,p_version uuid,p_roles text[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_graph jsonb; v_cols jsonb; v_revision bigint; v_board jsonb;
begin
 perform private.e1_admin_guard(p_token,p_expected_revision);
 v_graph:=public.local_crm_process_editor_get(p_token,p_version);
 if (v_graph->>'published')::boolean or (v_graph->>'version_no')::integer<>1 then raise exception 'Initial unpublished version required' using errcode='55000'; end if;
 if (v_graph->>'graph_valid')::boolean is distinct from true then raise exception 'Invalid process graph' using errcode='22023'; end if;
 if jsonb_array_length(v_graph->'stages') not between 2 and 24 then raise exception 'Board column limit exceeded' using errcode='22023'; end if;
 if exists(select 1 from private.crm_primary_boards where process_id=(v_graph->>'process_id')::uuid) then raise exception 'Primary board already exists' using errcode='55000'; end if;
 select jsonb_agg(jsonb_build_object('id',s.value->>'id','name',s.value->>'name','stage_ids',jsonb_build_array(s.value->>'id')) order by s.ord) into v_cols from jsonb_array_elements(v_graph->'stages') with ordinality as s(value,ord);
 v_revision:=public.local_crm_publish_process(p_token,p_expected_revision,p_version);
 v_board:=public.local_crm_board_save(p_token,v_revision,null,v_graph->>'name',true,v_cols,p_roles);
 insert into private.crm_primary_boards(board_id,process_id) values((v_board->>'id')::uuid,(v_graph->>'process_id')::uuid);
 return v_board||jsonb_build_object('version_id',p_version,'published',true);
end;
$$;
revoke all on function public.local_crm_primary_board_publish(text,bigint,uuid,text[]) from public,anon,authenticated;
grant execute on function public.local_crm_primary_board_publish(text,bigint,uuid,text[]) to service_role;
