-- Publish a subsequent graph version while retaining every historic stage mapping.
-- p_mapping: object keyed by new stage UUID, value = stable column UUID.
create or replace function public.local_crm_primary_board_update(p_token text,p_expected_revision bigint,p_version uuid,p_mapping jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_actor uuid; v_graph jsonb; v_board uuid; v_old jsonb; v_columns jsonb; v_revision bigint; v_roles text[];
begin
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 v_graph:=public.local_crm_process_editor_get(p_token,p_version);
 if v_graph is null or (v_graph->>'published')::boolean is distinct from false or (v_graph->>'version_no')::int<2 then raise exception 'Unpublished subsequent version required' using errcode='55000'; end if;
 select board_id into v_board from private.crm_primary_boards where process_id=(v_graph->>'process_id')::uuid;
 if not found then raise exception 'Primary board unavailable' using errcode='55000'; end if;
 if (v_graph->>'graph_valid')::boolean is distinct from true or jsonb_array_length(v_graph->'stages') not between 2 and 24 then raise exception 'Invalid board graph' using errcode='22023'; end if;
 if p_mapping is null or jsonb_typeof(p_mapping)<>'object' or octet_length(p_mapping::text)>8192 then raise exception 'Invalid column mapping' using errcode='22023'; end if;
 if (select count(*) from jsonb_each(p_mapping))<>jsonb_array_length(v_graph->'stages')
 or exists(select 1 from jsonb_array_elements(v_graph->'stages') s where not (p_mapping ? (s->>'id')))
 or exists(select 1 from jsonb_each(p_mapping) e where jsonb_typeof(e.value)<>'string' or (e.value#>>'{}') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
 or (select count(distinct value) from jsonb_each_text(p_mapping))<>jsonb_array_length(v_graph->'stages') then raise exception 'Mapping must cover stages one-to-one' using errcode='22023'; end if;
 -- New columns use their own new stage UUID; otherwise an existing column must be named explicitly.
 if exists(select 1 from jsonb_each_text(p_mapping) m where m.key<>m.value and not exists(select 1 from private.crm_board_columns c where c.board_id=v_board and c.id=m.value::uuid)) then raise exception 'Unknown stable column' using errcode='22023'; end if;
 v_old:=private.crm_board_config(v_board);
 if v_old is null then raise exception 'Board unavailable' using errcode='55000'; end if;
 with incoming as (
 select (p_mapping->>(s.value->>'id'))::uuid id,s.value->>'name' name,(s.value->>'id')::uuid stage_id,s.ord
 from jsonb_array_elements(v_graph->'stages') with ordinality s(value,ord)
 ), combined as (
 select i.id,i.name,i.ord,coalesce((select jsonb_agg(m.stage_id order by m.stage_id) from private.crm_board_stage_map m where m.board_id=v_board and m.column_id=i.id),'[]'::jsonb)||jsonb_build_array(i.stage_id) stage_ids from incoming i
 union all
 select c.id,c.name,100+c.position,coalesce((select jsonb_agg(m.stage_id order by m.stage_id) from private.crm_board_stage_map m where m.board_id=v_board and m.column_id=c.id),'[]'::jsonb) from private.crm_board_columns c where c.board_id=v_board and not exists(select 1 from incoming i where i.id=c.id)
 )
 select jsonb_agg(jsonb_build_object('id',id,'name',name,'stage_ids',stage_ids) order by ord) into v_columns from combined;
 if jsonb_array_length(v_columns)>24 or (select sum(jsonb_array_length(c->'stage_ids')) from jsonb_array_elements(v_columns) c)>512 then raise exception 'Historical column or stage limit exceeded' using errcode='22023'; end if;
 select coalesce(array_agg(role_slug order by role_slug),array[]::text[]) into v_roles from private.crm_board_role_grants where board_id=v_board;
 v_revision:=public.local_crm_publish_process(p_token,p_expected_revision,p_version);
 return public.local_crm_board_save(p_token,v_revision,v_board,v_old->>'name',(v_old->>'active')::boolean,v_columns,v_roles)||jsonb_build_object('version_id',p_version,'published',true);
end;
$$;
revoke all on function public.local_crm_primary_board_update(text,bigint,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.local_crm_primary_board_update(text,bigint,uuid,jsonb) to service_role;
