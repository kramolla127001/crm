-- Board-first initial publication: one transaction, existing owner guard and audit.
create or replace function public.local_crm_primary_board_publish(p_token text,p_expected_revision bigint,p_version uuid,p_roles text[])
returns jsonb language plpgsql security invoker set search_path to '' as $$
declare v_actor uuid; v_process uuid; v_name text; v_cols jsonb; v_revision bigint; v_board jsonb;
begin
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 select v.process_id,p.name into v_process,v_name from private.crm_process_versions v join private.e1_processes p on p.id=v.process_id where v.id=p_version and v.published_at is null and p.active;
 if not found then raise exception 'Draft unavailable' using errcode='55000'; end if;
 if exists(select 1 from private.crm_process_versions where process_id=v_process and published_at is not null) then raise exception 'Existing primary board requires version update' using errcode='55000'; end if;
 if not private.crm_validate_process_graph(p_version) then raise exception 'Invalid process graph' using errcode='22023'; end if;
 select jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'stage_ids',jsonb_build_array(s.id)) order by s.position) into v_cols from private.crm_process_stages s where s.version_id=p_version;
 if jsonb_array_length(v_cols)>24 then raise exception 'Board column limit exceeded' using errcode='22023'; end if;
 v_revision:=public.local_crm_publish_process(p_token,p_expected_revision,p_version);
 v_board:=public.local_crm_board_save(p_token,v_revision,null,v_name,true,v_cols,p_roles);
 return v_board||jsonb_build_object('version_id',p_version,'published',true);
end;
$$;
revoke all on function public.local_crm_primary_board_publish(text,bigint,uuid,text[]) from public,anon,authenticated;
grant execute on function public.local_crm_primary_board_publish(text,bigint,uuid,text[]) to service_role;
