-- Atomic board membership and existing idempotent configured creation.
create or replace function public.local_crm_board_request_create_configured(
 p_token text,p_board uuid,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,
 p_title text,p_description text,p_employees uuid[],p_wip_reason text,p_expected_version uuid,p_initial_values jsonb
) returns jsonb language plpgsql security definer set search_path to '' as $$
begin
 -- Serialize with board/process configuration mutations using the existing lock order.
 perform 1 from private.e1_admin_state where singleton for share;
 if not found then raise exception 'Authorization not configured' using errcode='42501'; end if;
 if private.crm_lock_mutation_actor(p_token) is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 if not exists(
  select 1 from private.crm_boards b
  join private.crm_board_stage_map m on m.board_id=b.id
  join private.crm_process_stages s on s.id=m.stage_id and s.is_initial
  join private.crm_process_versions v on v.id=s.version_id
  join private.e1_processes p on p.id=v.process_id
  where b.id=p_board and b.active and p.id=p_process and p.active
   and v.id=p_expected_version and v.published_at is not null
   and v.id=(select id from private.crm_process_versions where process_id=p_process and published_at is not null order by version_no desc limit 1)
 ) then raise exception 'Board creation context changed' using errcode='55000'; end if;
 -- Preserve the existing payload digest and key across both creation entry points.
 return public.local_crm_request_create_configured(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_employees,p_wip_reason,p_expected_version,p_initial_values);
end;
$$;
revoke all on function public.local_crm_board_request_create_configured(text,uuid,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.local_crm_board_request_create_configured(text,uuid,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb) to service_role;
