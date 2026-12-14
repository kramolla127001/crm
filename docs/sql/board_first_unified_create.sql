-- Unified board creation: existing owner, graph and publication guards remain authoritative.
-- The standard view is the board's built-in fallback, not an extra ACL or duplicated board.
create table private.crm_board_configuration_operations (
  actor_id uuid not null,
  operation_id uuid not null,
  operation_kind text not null check (operation_kind in ('create','update')),
  payload_digest bytea not null check (octet_length(payload_digest)=32),
  receipt jsonb not null check (jsonb_typeof(receipt)='object'),
  created_at timestamptz not null default now(),
  primary key (actor_id,operation_id)
);
alter table private.crm_board_configuration_operations enable row level security;
revoke all on table private.crm_board_configuration_operations from public,anon,authenticated,service_role;

create or replace function public.local_crm_board_create(p_token text,p_expected_revision bigint,p_operation_id uuid,p_name text,p_graph jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_actor uuid; v_current bigint; v_digest bytea; v_existing private.crm_board_configuration_operations%rowtype;
  v_draft jsonb; v_board jsonb; v_display jsonb; v_receipt jsonb; v_name text:=btrim(p_name);
begin
  select revision into v_current from private.e1_admin_state where singleton for update;
  v_actor:=private.e1_admin_guard(p_token,v_current);
  if p_operation_id is null or p_expected_revision is null or v_name is null or length(v_name) not between 1 and 120
    or jsonb_typeof(p_graph) is distinct from 'object' or pg_column_size(p_graph)>524288
    or jsonb_typeof(p_graph->'stages') is distinct from 'array' or jsonb_typeof(p_graph->'transitions') is distinct from 'array'
  then raise exception 'Invalid board definition' using errcode='22023'; end if;
  if jsonb_array_length(p_graph->'stages') not between 2 and 24
    or exists(select 1 from jsonb_array_elements(p_graph->'stages') s where jsonb_typeof(s->'name') is distinct from 'string' or length(btrim(s->>'name')) not between 1 and 120)
    or (select count(distinct lower(btrim(s->>'name'))) from jsonb_array_elements(p_graph->'stages') s)<>jsonb_array_length(p_graph->'stages')
  then raise exception 'Invalid or duplicate board columns' using errcode='22023'; end if;
  v_digest:=pg_catalog.sha256(pg_catalog.convert_to(jsonb_build_object('name',v_name,'graph',p_graph)::text,'UTF8'));
  select * into v_existing from private.crm_board_configuration_operations where actor_id=v_actor and operation_id=p_operation_id;
  if found then
    if v_existing.operation_kind<>'create' or v_existing.payload_digest<>v_digest then
      raise exception 'Operation key already used for a different configuration' using errcode='40001';
    end if;
    return v_existing.receipt;
  end if;
  if p_expected_revision is distinct from v_current then raise exception 'Configuration revision conflict' using errcode='40001'; end if;
  v_draft:=public.local_crm_process_draft_save(p_token,p_expected_revision,null,null,v_name,p_graph);
  v_board:=public.local_crm_primary_board_publish(p_token,(v_draft->>'configuration_revision')::bigint,(v_draft->>'version_id')::uuid,array[]::text[]);
  -- The existing standard view fallback has no saved-view row and is always ACL-limited.
  v_display:=public.local_crm_board_display_set(p_token,(v_board->>'id')::uuid,(v_board->>'configuration_revision')::bigint,array['number','stage_name','terminal']::text[]);
  v_receipt:=v_board||jsonb_build_object('configuration_revision',v_display->>'configuration_revision','operation_id',p_operation_id);
  insert into private.crm_board_configuration_operations(actor_id,operation_id,operation_kind,payload_digest,receipt)
  values(v_actor,p_operation_id,'create',v_digest,v_receipt);
  return v_receipt;
end;
$$;
revoke all on function public.local_crm_board_create(text,bigint,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.local_crm_board_create(text,bigint,uuid,text,jsonb) to service_role;

-- Board-addressed owner-only configuration read: no independently selected process.
create or replace function public.local_crm_board_configuration_get(p_token text,p_board uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare v_current bigint; v_version uuid; v_graph jsonb; v_board jsonb;
begin
  select revision into v_current from private.e1_admin_state where singleton for update;
  perform private.e1_admin_guard(p_token,v_current);
  select v.id into v_version from private.crm_primary_boards pb
  join private.crm_process_versions v on v.process_id=pb.process_id
  where pb.board_id=p_board and v.published_at is not null
  order by v.version_no desc limit 1;
  if not found then raise exception 'Board configuration unavailable' using errcode='55000'; end if;
  v_graph:=public.local_crm_process_editor_get(p_token,v_version);
  v_board:=private.crm_board_config(p_board);
  if v_graph is null or v_board is null then raise exception 'Board configuration unavailable' using errcode='55000'; end if;
  return jsonb_build_object('board',v_board,'graph',v_graph,'configuration_revision',v_current::text);
end;
$$;
revoke all on function public.local_crm_board_configuration_get(text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.local_crm_board_configuration_get(text,uuid) to service_role;
