-- Add read-only creation context to the existing authorized board projection.
-- No new permission is granted; ordinary request creation remains server-authorized.
create or replace function public.local_crm_board_get(p_token text,p_board uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare v_actor uuid; v_revision bigint; v_result jsonb; v_contexts jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select a.revision into v_revision from private.e1_admin_state a join public.profiles p on p.id=a.owner_id and p.role='superuser' where a.singleton and a.owner_id=v_actor;
 if found then
  v_result:=private.crm_board_config(p_board)||jsonb_build_object('configuration_revision',v_revision::text);
 else
  select jsonb_build_object('id',b.id,'name',b.name,'active',b.active,'columns',
   coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name) order by c.position) from private.crm_board_columns c where c.board_id=b.id),'[]'::jsonb))
  into v_result from private.crm_boards b where b.id=p_board;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('process_id',p.id,'version_id',v.id) order by p.id),'[]'::jsonb) into v_contexts
 from private.e1_processes p
 join lateral (select id from private.crm_process_versions where process_id=p.id and published_at is not null order by version_no desc limit 1) v on true
 where p.active and (v_result->>'active')::boolean
 and exists(select 1 from private.crm_process_stages s join private.crm_board_stage_map m on m.stage_id=s.id where s.version_id=v.id and s.is_initial and m.board_id=p_board)
 and private.crm_validate_process_graph(v.id)
 and exists(select 1 from (
  select null::uuid department_id,null::uuid team_id
  union all select d.id,null::uuid from private.e1_departments d where d.active
  union all select d.id,t.id from private.e1_teams t join private.e1_departments d on d.id=t.department_id where t.active and d.active
 ) c where private.crm_may_create_request(p_token,p.id,c.department_id,c.team_id));
 return v_result||jsonb_build_object('creation_contexts',v_contexts);
end;
$$;
revoke all on function public.local_crm_board_get(text,uuid) from public,anon,authenticated;
grant execute on function public.local_crm_board_get(text,uuid) to service_role;
