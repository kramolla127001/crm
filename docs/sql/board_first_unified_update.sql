
-- Board configuration is atomic; archived logical columns remain mapped for history.
alter table private.crm_board_columns add column archived_at timestamptz;
alter table private.crm_board_columns drop constraint crm_board_columns_board_id_position_key;
create unique index crm_board_columns_active_position_uq on private.crm_board_columns(board_id,position) where archived_at is null;

create function private.crm_stage_label(p_stage uuid) returns text language sql stable set search_path to '' as $$
 select coalesce((select c.name from private.crm_process_stages s
 join private.crm_process_versions v on v.id=s.version_id
 join private.crm_primary_boards pb on pb.process_id=v.process_id
 join private.crm_board_stage_map m on m.board_id=pb.board_id and m.stage_id=s.id
 join private.crm_board_columns c on c.board_id=m.board_id and c.id=m.column_id
 where s.id=p_stage),(select s.name from private.crm_process_stages s where s.id=p_stage));
$$;
revoke all on function private.crm_stage_label(uuid) from public,anon,authenticated,service_role;
create function private.crm_board_layout_has_visible(p_board uuid,p_hidden uuid[]) returns boolean language sql stable set search_path to '' as $$
 select exists(select 1 from private.crm_board_columns c where c.board_id=p_board and c.archived_at is null and not(c.id=any(coalesce(p_hidden,array[]::uuid[]))));
$$;
revoke all on function private.crm_board_layout_has_visible(uuid,uuid[]) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.local_crm_board_get(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
   coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name) order by c.position) from private.crm_board_columns c where c.board_id=b.id and c.archived_at is null),'[]'::jsonb))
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
 ) c where private.crm_acl_prospective_allowed(v_actor,'tasks.create',p.id,c.department_id,c.team_id,p_board));
 return v_result||jsonb_build_object('creation_contexts',v_contexts);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_cards(p_token text, p_board uuid, p_column uuid, p_limit integer, p_before bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) OR NOT EXISTS(SELECT 1 FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column AND archived_at IS NULL)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid card page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'process_id',q.process_id,'process_name',q.process_name,
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,private.crm_stage_label(s.id) stage_name,r.revision,s.is_terminal terminal
 FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.e1_processes p ON p.id=r.process_id JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column AND (p_before IS NULL OR r.number<p_before)
 AND private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',r.id,p_board)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_cards_filtered(p_token text, p_board uuid, p_column uuid, p_limit integer, p_before bigint, p_search text, p_terminal boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text; v_search text:=btrim(coalesce(p_search,''));
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) OR NOT EXISTS(SELECT 1 FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column AND archived_at IS NULL)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF length(v_search)>120 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid card page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'process_id',q.process_id,'process_name',q.process_name,
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal,'priority',q.priority,'responsible_group',(select case when count(*)=0 then jsonb_build_object('id','unassigned','name','Без ответственного') when count(*)=1 then jsonb_build_object('id',min(rr.user_id::text),'name',min(pf.full_name)) else jsonb_build_object('id','multiple','name','Несколько ответственных') end from private.crm_request_responsibles rr join public.profiles pf on pf.id=rr.user_id and pf.active where rr.request_id=q.id)) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,private.crm_stage_label(s.id) stage_name,r.revision,s.is_terminal terminal,r.priority
 FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.e1_processes p ON p.id=r.process_id JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column AND (p_before IS NULL OR r.number<p_before)
 AND (p_terminal IS NULL OR s.is_terminal=p_terminal)
 AND (v_search='' OR r.number::text=v_search OR strpos(lower(r.title),lower(v_search))>0)
 AND private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',r.id,p_board)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_move_options(p_token text, p_board uuid, p_request uuid, p_source uuid, p_expected_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_detail jsonb; v_choices jsonb; actor uuid; v_assign boolean; v_has_responsibles boolean;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 v_detail:=public.local_crm_request_in_board(p_token,p_board,p_request,'detail','{}'::jsonb);
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_boards WHERE id=p_board AND active)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM (v_detail->>'revision')::bigint
 OR NOT EXISTS(SELECT 1 FROM private.crm_board_stage_map WHERE board_id=p_board AND column_id=p_source AND stage_id=(v_detail->>'stage_id')::uuid)
 THEN RAISE EXCEPTION 'Board or request changed' USING errcode='40001'; END IF;
 v_assign:=coalesce((v_detail->>'can_assign_responsible')::boolean,false);
 v_has_responsibles:=cardinality(private.crm_responsible_ids(p_request))>0;
 SELECT coalesce(jsonb_agg(t.choice||jsonb_build_object(
   'column_id',c.id,'column_name',c.name,
   'can_assign_responsible',v_assign,
   'can_override_wip',coalesce((t.choice->>'can_override_wip')::boolean,false),
   'wip_capacity_reached',NOT capacity.ready,
   'direct_allowed',c.id<>p_source AND t.choice->>'blocked_reason' IS NULL
      AND (t.choice->>'require_confirmation')::boolean IS FALSE
      AND (t.choice->>'responsible_required')::boolean IS FALSE
      AND ((t.choice->>'terminal')::boolean IS TRUE OR NOT v_has_responsibles OR v_assign)
      AND capacity.ready)
   ORDER BY c.position,t.choice->>'name',t.choice->>'to_stage_id'),'[]'::jsonb) INTO v_choices
 FROM jsonb_array_elements(v_detail->'transitions') t(choice)
 JOIN private.crm_board_stage_map m ON m.board_id=p_board AND m.stage_id=(t.choice->>'to_stage_id')::uuid
 JOIN private.crm_board_columns c ON c.board_id=m.board_id AND c.id=m.column_id AND c.archived_at IS NULL
 CROSS JOIN LATERAL (SELECT private.crm_board_move_capacity_ready(p_request,m.stage_id) AS ready) capacity
 WHERE (t.choice->>'terminal')::boolean IS TRUE
 OR v_assign OR (NOT v_has_responsibles AND (t.choice->>'responsible_required')::boolean IS FALSE);
 RETURN jsonb_build_object('request_id',p_request,'revision',v_detail->>'revision','access_revision',v_detail->>'access_revision','source_column_id',p_source,'choices',v_choices);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_wip_warning_set(p_token text, p_expected_revision bigint, p_board uuid, p_column uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_old integer; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_limit IS NOT NULL AND p_limit NOT BETWEEN 1 AND 1000000 THEN RAISE EXCEPTION 'Invalid warning limit' USING errcode='22023'; END IF;
 SELECT wip_warning_limit INTO v_old FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column AND archived_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown board column' USING errcode='22023'; END IF;
 IF v_old IS DISTINCT FROM p_limit THEN
  UPDATE private.crm_board_columns SET wip_warning_limit=p_limit WHERE board_id=p_board AND id=p_column AND archived_at IS NULL;
  v_revision:=private.e1_admin_record(v_actor,'board.wip.warning.set',p_board::text||':'||p_column::text,jsonb_build_object('warning_limit',v_old),jsonb_build_object('warning_limit',p_limit));
 ELSE v_revision:=p_expected_revision; END IF;
 RETURN jsonb_build_object('column_id',p_column,'warning_limit',p_limit,'configuration_revision',v_revision::text);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_wip_warnings(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_board jsonb; v_items jsonb;
BEGIN
 v_board:=public.local_crm_board_get(p_token,p_board);
 SELECT coalesce(jsonb_agg(jsonb_build_object('column_id',c.id,'warning_limit',c.wip_warning_limit,
 'visible_active_count',CASE WHEN c.wip_warning_limit IS NOT NULL THEN q.n::text ELSE NULL END,
 'warning',c.wip_warning_limit IS NOT NULL AND q.n>=c.wip_warning_limit) ORDER BY c.position),'[]'::jsonb)
 INTO v_items FROM private.crm_board_columns c
 LEFT JOIN LATERAL (
 SELECT count(*) n FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id AND NOT s.is_terminal
 WHERE c.wip_warning_limit IS NOT NULL AND m.board_id=c.board_id AND m.column_id=c.id
 AND private.crm_acl_request_allowed(private.local_actor(p_token),'tasks.view_details',r.id,p_board)
 ) q ON true WHERE c.board_id=p_board AND c.archived_at IS NULL;
 RETURN jsonb_build_object('items',v_items)||
 CASE WHEN v_board ? 'configuration_revision' THEN jsonb_build_object('configuration_revision',v_board->>'configuration_revision') ELSE '{}'::jsonb END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_view_layout(p_token text, p_board uuid, p_view uuid, p_shared boolean, p_revision bigint, p_order uuid[], p_hidden uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 or exists(select 1 from unnest(p_order||p_hidden) x where not exists(select 1 from private.crm_board_columns c where c.board_id=p_board and c.archived_at is null and c.id=x))
 or not exists(select 1 from private.crm_board_columns c where c.board_id=p_board and c.archived_at is null and not(c.id=any(p_hidden)))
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
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_effective_view(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_view jsonb; v_source text;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select jsonb_build_object('id',v.id,'name',v.name,'search',v.search,'terminal',v.terminal,'card_fields',v.card_fields,'column_order',v.column_order,'hidden_columns',v.hidden_columns,'group_by',v.group_by,'revision',v.revision::text,'is_default',true)
 into v_view from private.crm_board_views v where v.board_id=p_board and v.user_id=v_actor and v.active and v.is_default and private.crm_board_layout_has_visible(v.board_id,v.hidden_columns);
 if v_view is not null then return jsonb_build_object('source','personal','view',v_view); end if;
 select jsonb_build_object('id',v.id,'name',v.name,'search',v.search,'terminal',v.terminal,'card_fields',v.card_fields,'column_order',v.column_order,'hidden_columns',v.hidden_columns,'group_by',v.group_by,'revision',v.revision::text),
 case when a.employee_id is not null then 'employee' when a.team_id is not null then 'team' else 'role' end
 into v_view,v_source
 from private.crm_board_view_assignments a
 join private.crm_board_shared_views v on v.id=a.view_id and v.board_id=a.board_id and v.active and private.crm_board_layout_has_visible(v.board_id,v.hidden_columns)
 where a.board_id=p_board and (
 a.employee_id=v_actor or
 exists(select 1 from private.e1_team_members m join private.e1_teams t on t.id=m.team_id and t.active where m.user_id=v_actor and m.active and m.team_id=a.team_id)
 or exists(select 1 from public.profiles p join public.app_roles r on r.slug=p.role and r.active where p.id=v_actor and p.active and p.role=a.role_slug))
 order by case when a.employee_id is not null then 1 when a.team_id is not null then 2 else 3 end,a.priority,a.id limit 1;
 return jsonb_build_object('source',coalesce(v_source,'standard'),'view',v_view);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_view_default(p_token text, p_board uuid, p_view uuid, p_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if not private.crm_board_layout_has_visible(p_board,v_row.hidden_columns) then raise exception 'View configuration required' using errcode='22023'; end if;
  if v_row.revision is distinct from p_revision then raise exception 'View changed' using errcode='40001'; end if;
 elsif p_revision is not null then raise exception 'Invalid default' using errcode='22023'; end if;
 update private.crm_board_views set is_default=false,revision=revision+1,updated_at=now() where board_id=p_board and user_id=v_actor and active and is_default and id is distinct from p_view;
 if p_view is not null then
  update private.crm_board_views set is_default=true,revision=revision+1,updated_at=now() where id=p_view and not is_default;
 end if;
 return jsonb_build_object('default_view_id',p_view);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_views(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_items jsonb;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns,'requires_configuration',not private.crm_board_layout_has_visible(board_id,hidden_columns),'group_by',group_by,'is_default',is_default) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_views where board_id=p_board and user_id=v_actor and active;
 return jsonb_build_object('items',v_items);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_shared_views(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_items jsonb; v_manage boolean;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 select exists(select 1 from private.e1_admin_state a join public.profiles p on p.id=a.owner_id and p.role='superuser' where a.singleton and a.owner_id=v_actor) into v_manage;
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'search',search,'terminal',terminal,'card_fields',card_fields,'revision',revision::text,'column_order',column_order,'hidden_columns',hidden_columns,'requires_configuration',not private.crm_board_layout_has_visible(board_id,hidden_columns),'group_by',group_by) order by lower(name),id),'[]'::jsonb) into v_items from private.crm_board_shared_views where board_id=p_board and active;
 return jsonb_build_object('items',v_items,'can_manage',v_manage);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_view_assignment_set(p_token text, p_board uuid, p_revision bigint, p_view uuid, p_employee uuid, p_team uuid, p_role text, p_priority integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_old jsonb; v_new jsonb; v_id uuid; v_revision bigint;
begin
 v_actor:=private.e1_admin_guard(p_token,p_revision);
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 if num_nonnulls(p_employee,p_team,p_role)<>1 or p_priority is null or p_priority not between 0 and 10000 then raise exception 'Invalid assignment' using errcode='22023'; end if;
 if p_view is not null then
  if not exists(select 1 from private.crm_board_shared_views where id=p_view and board_id=p_board and active and private.crm_board_layout_has_visible(board_id,hidden_columns)) then raise exception 'Shared view unavailable' using errcode='22023'; end if;
  if p_employee is not null and not exists(select 1 from public.profiles where id=p_employee and active) then raise exception 'Employee unavailable' using errcode='22023'; end if;
  if p_team is not null and not exists(select 1 from private.e1_teams where id=p_team and active) then raise exception 'Team unavailable' using errcode='22023'; end if;
  if p_role is not null and not exists(select 1 from public.app_roles where slug=p_role and active) then raise exception 'Role unavailable' using errcode='22023'; end if;
 end if;
 select a.id,to_jsonb(a) into v_id,v_old from private.crm_board_view_assignments a where a.board_id=p_board and (a.employee_id=p_employee or a.team_id=p_team or a.role_slug=p_role) for update;
 if p_view is null then
  if v_id is null then return jsonb_build_object('configuration_revision',p_revision::text,'assignment',null); end if;
  delete from private.crm_board_view_assignments where id=v_id;
 elsif v_id is null then
  insert into private.crm_board_view_assignments(board_id,view_id,employee_id,team_id,role_slug,priority) values(p_board,p_view,p_employee,p_team,p_role,p_priority) returning id into v_id;
 else
  update private.crm_board_view_assignments set view_id=p_view,priority=p_priority where id=v_id;
 end if;
 select to_jsonb(a) into v_new from private.crm_board_view_assignments a where a.id=v_id;
 v_revision:=private.e1_admin_record(v_actor,'board.view.assignment',v_id::text,coalesce(v_old,'null'::jsonb),coalesce(v_new,'null'::jsonb));
 return jsonb_build_object('configuration_revision',v_revision::text,'assignment',v_new);
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_view_assignments(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid; v_rev bigint;
begin
 v_actor:=private.local_actor(p_token);
 if v_actor is null then raise exception 'Session expired' using errcode='28000'; end if;
 select revision into v_rev from private.e1_admin_state where singleton and owner_id=v_actor;
 if not found or not exists(select 1 from public.profiles where id=v_actor and active and role='superuser') then raise exception 'Owner authorization required' using errcode='42501'; end if;
 if not private.crm_board_visible(p_token,p_board) then raise exception 'Board access denied' using errcode='42501'; end if;
 return jsonb_build_object('configuration_revision',v_rev::text,
 'items',coalesce((select jsonb_agg(to_jsonb(a) order by a.priority,a.id) from private.crm_board_view_assignments a where a.board_id=p_board),'[]'::jsonb),
 'employees',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.full_name) order by p.full_name,p.id) from public.profiles p where p.active),'[]'::jsonb),
 'teams',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.name) order by t.name,t.id) from private.e1_teams t where t.active),'[]'::jsonb),
 'roles',coalesce((select jsonb_agg(jsonb_build_object('id',r.slug,'name',r.name) order by r.name,r.slug) from public.app_roles r where r.active),'[]'::jsonb),
 'views',coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'name',v.name) order by v.name,v.id) from private.crm_board_shared_views v where v.board_id=p_board and v.active and private.crm_board_layout_has_visible(v.board_id,v.hidden_columns)),'[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_configuration_get(p_token text, p_board uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_graph:=jsonb_set(v_graph,'{stages}',coalesce((select jsonb_agg(s.value||jsonb_build_object('name',c.name) order by c.position)
    from jsonb_array_elements(v_graph->'stages') s(value)
    join private.crm_board_stage_map m on m.board_id=p_board and m.stage_id=(s.value->>'id')::uuid
    join private.crm_board_columns c on c.board_id=m.board_id and c.id=m.column_id and c.archived_at is null),'[]'::jsonb));
  if v_graph is null or v_board is null then raise exception 'Board configuration unavailable' using errcode='55000'; end if;
  return jsonb_build_object('board',v_board,'graph',v_graph,'configuration_revision',v_current::text);
end;
$function$;

CREATE OR REPLACE FUNCTION private.crm_board_config(p_board uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('id',b.id,'name',b.name,'active',b.active,
 'allowed_roles',coalesce((SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug) FROM private.crm_board_role_grants g WHERE g.board_id=b.id),'[]'::jsonb),
 'columns',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,
 'stage_ids',coalesce((SELECT jsonb_agg(m.stage_id ORDER BY m.stage_id) FROM private.crm_board_stage_map m WHERE m.board_id=b.id AND m.column_id=c.id),'[]'::jsonb))
 ORDER BY c.position) FROM private.crm_board_columns c WHERE c.board_id=b.id AND c.archived_at IS NULL),'[]'::jsonb))
 FROM private.crm_boards b WHERE b.id=p_board;
$function$;

CREATE OR REPLACE FUNCTION private.crm_acl_mapped_stages(p_board uuid, p_version uuid)
 RETURNS TABLE(stage_id uuid, stage_name text, stage_position integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT s.id,c.name,c.position FROM private.crm_board_stage_map m
 JOIN private.crm_board_columns c ON c.board_id=m.board_id AND c.id=m.column_id
 JOIN private.crm_process_stages s ON s.id=m.stage_id
 JOIN private.crm_process_versions v ON v.id=s.version_id AND v.published_at IS NOT NULL
 WHERE m.board_id=p_board AND v.id=p_version;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_detail(p_token text, p_request uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_result jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'description',q.description,
 'priority',q.priority,'process_id',q.process_id,'process_name',p.name,'stage_id',q.stage_id,'stage_name',private.crm_stage_label(s.id),
 'version_id',q.version_id,'revision',q.revision::text,'terminal',s.is_terminal,
 'responsible_required',s.responsible_required,
 'stage_responsible_ids',private.crm_responsible_ids(q.id),
 'stage_responsibles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',z.user_id,'name',rp.full_name,'needs_review',NOT private.crm_acl_responsible_in_context(q.id,z.user_id,q.stage_id,NULL::uuid)) ORDER BY rp.full_name,z.user_id) FROM private.crm_request_responsibles z JOIN public.profiles rp ON rp.id=z.user_id WHERE z.request_id=q.id),'[]'::jsonb),
 'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),
 'can_view_history',private.crm_has_request_permission(p_token,'history.view',q.id),
 'can_view_participants',private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_view_wip_audit',private.crm_has_request_permission(p_token,'requests.wip_audit_view',q.id),
 'can_override_wip',private.crm_has_request_permission(p_token,'requests.wip_override',q.id),
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',private.crm_stage_label(dest.id),'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none' AND private.crm_acl_request_edge_allowed(v_actor,q.id,e.to_stage_id)),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',private.crm_stage_label(dest.id),'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) OR NOT private.crm_field_condition_groups_ready(q.id,e.field_conditions,e.field_condition_groups) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END)||private.crm_transition_client_access(v_actor,q.id,dest.id,NULL::uuid) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND private.crm_acl_request_transition_allowed(v_actor,q.id,e.to_stage_id)),'[]'::jsonb) ELSE '[]'::jsonb END)
 INTO v_result FROM private.crm_requests q JOIN private.e1_processes p ON p.id=q.process_id
 JOIN private.crm_process_versions v ON v.id=q.version_id
 JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_request_list(p_token text, p_limit integer, p_before bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid request page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,
 'process_id',q.process_id,'process_name',q.process_name,'stage_id',q.stage_id,'stage_name',q.stage_name,
 'revision',q.revision::text,'terminal',q.terminal) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,private.crm_stage_label(s.id) stage_name,r.revision,s.is_terminal terminal
 FROM private.crm_requests r JOIN private.e1_processes p ON p.id=r.process_id
 JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE (p_before IS NULL OR r.number<p_before)
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN
  v_items:=v_items-p_limit; v_next:=v_items->(p_limit-1)->>'number';
 END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_board_save(p_token text, p_expected_revision bigint, p_board uuid, p_name text, p_active boolean, p_columns jsonb, p_roles text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_id uuid:=p_board; v_old jsonb; v_new jsonb; v_revision bigint; v_col jsonb; v_stage jsonb; v_colid uuid; v_pos integer:=0; v_count integer:=0; v_name text:=btrim(p_name); v_old_limits jsonb:='{}'::jsonb; v_new_limits jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_board IS NOT NULL AND EXISTS(SELECT 1 FROM private.crm_board_configuration_operations o WHERE o.operation_kind='create' AND o.receipt->>'id'=p_board::text) THEN RAISE EXCEPTION 'Use unified board configuration' USING errcode='55000'; END IF;
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 1 AND 120 OR p_active IS NULL
 OR p_columns IS NULL OR jsonb_typeof(p_columns)<>'array' OR octet_length(p_columns::text)>262144
 OR p_roles IS NULL OR cardinality(p_roles)<>0 OR array_position(p_roles,NULL) IS NOT NULL
 THEN RAISE EXCEPTION 'Invalid board definition' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_columns) NOT BETWEEN 1 AND 24
 THEN RAISE EXCEPTION 'Invalid board column count' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(p_roles) x(slug) WHERE NOT EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=x.slug AND r.active AND NOT r.is_system AND r.slug NOT IN ('superuser','pending')))
 THEN RAISE EXCEPTION 'Invalid board role' USING errcode='22023'; END IF;
 IF v_id IS NULL THEN
  INSERT INTO private.crm_boards(name,active) VALUES(v_name,p_active) RETURNING id INTO v_id;
  v_old:='null'::jsonb;
 ELSE
  v_old:=private.crm_board_config(v_id);
  IF v_old IS NULL THEN RAISE EXCEPTION 'Unknown board' USING errcode='22023'; END IF;
  v_old_limits:=private.crm_board_warning_config(v_id);
  UPDATE private.crm_boards SET name=v_name,active=p_active WHERE id=v_id;
  DELETE FROM private.crm_board_stage_map WHERE board_id=v_id;
  DELETE FROM private.crm_board_columns WHERE board_id=v_id;
  DELETE FROM private.crm_board_role_grants WHERE board_id=v_id;
 END IF;
 FOR v_col IN SELECT value FROM jsonb_array_elements(p_columns) LOOP
  IF jsonb_typeof(v_col)<>'object' OR NOT (v_col ?& ARRAY['id','name','stage_ids']) OR (v_col-ARRAY['id','name','stage_ids'])<>'{}'::jsonb
  OR jsonb_typeof(v_col->'id')<>'string' OR jsonb_typeof(v_col->'name')<>'string' OR jsonb_typeof(v_col->'stage_ids')<>'array'
  OR length(btrim(v_col->>'name')) NOT BETWEEN 1 AND 120
  THEN RAISE EXCEPTION 'Invalid board column' USING errcode='22023'; END IF;
  v_colid:=(v_col->>'id')::uuid;
  INSERT INTO private.crm_board_columns(board_id,id,name,position,wip_warning_limit) VALUES(v_id,v_colid,btrim(v_col->>'name'),v_pos,(v_old_limits->>v_colid::text)::integer);
  v_pos:=v_pos+1;
  v_count:=v_count+jsonb_array_length(v_col->'stage_ids');
  IF v_count>512 THEN RAISE EXCEPTION 'Board stage limit' USING errcode='22023'; END IF;
  FOR v_stage IN SELECT value FROM jsonb_array_elements(v_col->'stage_ids') LOOP
   IF jsonb_typeof(v_stage)<>'string' OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=(v_stage#>>'{}')::uuid AND v.published_at IS NOT NULL)
   THEN RAISE EXCEPTION 'Board stage must be published' USING errcode='22023'; END IF;
   INSERT INTO private.crm_board_stage_map(board_id,column_id,stage_id) VALUES(v_id,v_colid,(v_stage#>>'{}')::uuid);
  END LOOP;
 END LOOP;
 INSERT INTO private.crm_board_role_grants(board_id,role_slug) SELECT DISTINCT v_id,x FROM unnest(p_roles) x;
 v_new:=private.crm_board_config(v_id);
 v_new_limits:=private.crm_board_warning_config(v_id);
 v_revision:=private.e1_admin_record(v_actor,'board.save',v_id::text,
 CASE WHEN v_old='null'::jsonb THEN v_old ELSE v_old||jsonb_build_object('wip_warning_limits',v_old_limits) END,
 v_new||jsonb_build_object('wip_warning_limits',v_new_limits));
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$function$;

create function public.local_crm_board_configuration_update(p_token text,p_expected_revision bigint,p_operation_id uuid,p_board uuid,p_name text,p_active boolean,p_graph jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
 v_actor uuid; v_current bigint; v_process uuid; v_version uuid; v_digest bytea; v_existing private.crm_board_configuration_operations%rowtype;
 v_name text:=btrim(p_name); v_old jsonb; v_old_graph jsonb; v_new_graph jsonb; v_old_shape jsonb; v_shape jsonb; v_draft jsonb;
 v_columns jsonb:='{}'; v_ids jsonb:='{}'; v_incoming uuid[]:=array[]::uuid[]; v_new_columns uuid[]:=array[]::uuid[];
 v_removed uuid[]; v_col uuid; v_id uuid; v_new_id uuid; v_s jsonb; v_policy jsonb; v_pos integer:=0;
 v_structural boolean; v_revision bigint; v_receipt jsonb; v_rule uuid;
begin
 select revision into v_current from private.e1_admin_state where singleton for update;
 v_actor:=private.e1_admin_guard(p_token,v_current);
 if p_operation_id is null or p_expected_revision is null or p_board is null or p_active is null or v_name is null or length(v_name) not between 1 and 120
 or jsonb_typeof(p_graph) is distinct from 'object' or pg_column_size(p_graph)>524288
 or (p_graph-array['stages','transitions','fields','form_layout','analytics_policy'])<>'{}'::jsonb
 or jsonb_typeof(p_graph->'stages') is distinct from 'array' or jsonb_typeof(p_graph->'transitions') is distinct from 'array'
 then raise exception 'Invalid board definition' using errcode='22023'; end if;
 if jsonb_array_length(p_graph->'stages') not between 2 and 24
 or exists(select 1 from jsonb_array_elements(p_graph->'stages') s where jsonb_typeof(s) is distinct from 'object' or jsonb_typeof(s->'id') is distinct from 'string' or (s->>'id') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or jsonb_typeof(s->'name') is distinct from 'string' or length(btrim(s->>'name')) not between 1 and 120)
 or (select count(distinct lower(btrim(s->>'name'))) from jsonb_array_elements(p_graph->'stages') s)<>jsonb_array_length(p_graph->'stages')
 or (select count(distinct s->>'id') from jsonb_array_elements(p_graph->'stages') s)<>jsonb_array_length(p_graph->'stages')
 then raise exception 'Invalid or duplicate board columns' using errcode='22023'; end if;
 v_digest:=pg_catalog.sha256(pg_catalog.convert_to(jsonb_build_object('board',p_board,'name',v_name,'active',p_active,'graph',p_graph)::text,'UTF8'));
 select * into v_existing from private.crm_board_configuration_operations where actor_id=v_actor and operation_id=p_operation_id;
 if found then
  if v_existing.operation_kind<>'update' or v_existing.payload_digest<>v_digest then raise exception 'Operation key already used for a different configuration' using errcode='40001'; end if;
  return v_existing.receipt;
 end if;
 if p_expected_revision is distinct from v_current then raise exception 'Configuration revision conflict' using errcode='40001'; end if;
 select pb.process_id,v.id into v_process,v_version from private.crm_primary_boards pb join private.crm_process_versions v on v.process_id=pb.process_id and v.published_at is not null where pb.board_id=p_board order by v.version_no desc limit 1;
 if not found then raise exception 'Board configuration unavailable' using errcode='55000'; end if;
 v_old:=private.crm_board_config(p_board); v_old_graph:=private.crm_graph_snapshot(v_version);
 -- Resolve only the current physical stage IDs or brand-new IDs. Never accept a client mapping.
 for v_s in select value from jsonb_array_elements(p_graph->'stages') loop
  v_id:=(v_s->>'id')::uuid; v_col:=null;
  select m.column_id into v_col from private.crm_board_stage_map m join private.crm_process_stages s on s.id=m.stage_id and s.version_id=v_version
   join private.crm_board_columns c on c.board_id=m.board_id and c.id=m.column_id and c.archived_at is null where m.board_id=p_board and m.stage_id=v_id;
  if v_col is null then
   if exists(select 1 from private.crm_process_stages where id=v_id) or exists(select 1 from private.crm_board_columns where id=v_id)
   then raise exception 'Column identity unavailable' using errcode='22023'; end if;
   v_col:=v_id; v_new_columns:=array_append(v_new_columns,v_col);
  end if;
  if v_col=any(v_incoming) then raise exception 'Duplicate logical column' using errcode='22023'; end if;
  v_incoming:=array_append(v_incoming,v_col); v_columns:=v_columns||jsonb_build_object(v_id::text,v_col);
 end loop;
 select coalesce(array_agg(id),array[]::uuid[]) into v_removed from private.crm_board_columns where board_id=p_board and archived_at is null and not(id=any(v_incoming));
 -- Existing requests and all their reachable historical transitions must stay usable.
 if cardinality(v_removed)>0 and exists(
  with recursive reachable(version_id,stage_id) as (
   select r.version_id,r.stage_id from private.crm_requests r where r.process_id=v_process
   union select e.version_id,e.to_stage_id from reachable x join private.crm_process_transitions e on e.version_id=x.version_id and e.from_stage_id=x.stage_id
  ) select 1 from reachable x join private.crm_board_stage_map m on m.board_id=p_board and m.stage_id=x.stage_id where m.column_id=any(v_removed)
 ) then raise exception 'Column is occupied or reachable from an existing request' using errcode='55000'; end if;
 -- Compare canonical graph shape, excluding presentation names and ordering.
 v_old_shape:=jsonb_build_object('stages',(select jsonb_agg(s-'name' order by s->>'id') from jsonb_array_elements(v_old_graph->'stages') s),
 'transitions',(select coalesce(jsonb_agg(e order by e->>'from_stage_id',e->>'to_stage_id'),'[]'::jsonb) from jsonb_array_elements(v_old_graph->'transitions') e),
 'fields',v_old_graph->'fields','form_layout',v_old_graph->'form_layout','analytics_policy',v_old_graph->'analytics_policy');
 v_shape:=jsonb_build_object('stages',(select jsonb_agg(s-'name' order by s->>'id') from jsonb_array_elements(p_graph->'stages') s),
 'transitions',(select coalesce(jsonb_agg(e order by e->>'from_stage_id',e->>'to_stage_id'),'[]'::jsonb) from jsonb_array_elements(p_graph->'transitions') e),
 'fields',p_graph->'fields','form_layout',p_graph->'form_layout','analytics_policy',p_graph->'analytics_policy');
 v_structural:=v_shape is distinct from v_old_shape;
 v_revision:=v_current;
 if v_structural then
  if exists(select 1 from jsonb_array_elements(coalesce(p_graph->'fields','[]'::jsonb)) f where coalesce(f->'stage_access','[]'::jsonb)<>'[]'::jsonb or coalesce(f->'view_roles','[]'::jsonb)<>'[]'::jsonb or coalesce(f->'edit_roles','[]'::jsonb)<>'[]'::jsonb) then raise exception 'Field access must be configured in board ACL' using errcode='22023'; end if;
  for v_s in select value from jsonb_array_elements(p_graph->'stages') loop
   v_ids:=v_ids||jsonb_build_object(v_s->>'id',gen_random_uuid());
  end loop;
  if exists(select 1 from jsonb_array_elements(p_graph->'transitions') e where not(v_ids ? (e->>'from_stage_id')) or not(v_ids ? (e->>'to_stage_id'))) then raise exception 'Invalid transition endpoint' using errcode='22023'; end if;
  v_new_graph:=p_graph||jsonb_build_object(
   'stages',(select jsonb_agg(s.value||jsonb_build_object('id',v_ids->(s.value->>'id')) order by s.ord) from jsonb_array_elements(p_graph->'stages') with ordinality s(value,ord)),
   'transitions',(select coalesce(jsonb_agg(e.value||jsonb_build_object('from_stage_id',v_ids->(e.value->>'from_stage_id'),'to_stage_id',v_ids->(e.value->>'to_stage_id')) order by e.ord),'[]'::jsonb) from jsonb_array_elements(p_graph->'transitions') with ordinality e(value,ord)));
  v_policy:=coalesce(p_graph->'analytics_policy','{}'::jsonb);
  if v_policy ? 'cycle_start_stage_id' and v_policy->>'cycle_start_stage_id' is not null then
   if not(v_ids ? (v_policy->>'cycle_start_stage_id')) then raise exception 'Invalid cycle start' using errcode='22023'; end if;
   v_policy:=v_policy||jsonb_build_object('cycle_start_stage_id',v_ids->(v_policy->>'cycle_start_stage_id'));
  end if;
  if v_policy ? 'outcomes' then
   if exists(select 1 from jsonb_each(v_policy->'outcomes') e where not(v_ids ? e.key)) then raise exception 'Invalid outcome column' using errcode='22023'; end if;
   v_policy:=v_policy||jsonb_build_object('outcomes',(select coalesce(jsonb_object_agg(v_ids->>e.key,e.value),'{}'::jsonb) from jsonb_each(v_policy->'outcomes') e));
  end if;
  if v_policy ? 'stage_sla_minutes' then
   if exists(select 1 from jsonb_each(v_policy->'stage_sla_minutes') e where not(v_ids ? e.key)) then raise exception 'Invalid SLA column' using errcode='22023'; end if;
   v_policy:=v_policy||jsonb_build_object('stage_sla_minutes',(select coalesce(jsonb_object_agg(v_ids->>e.key,e.value),'{}'::jsonb) from jsonb_each(v_policy->'stage_sla_minutes') e));
  end if;
  v_new_graph:=v_new_graph||jsonb_build_object('analytics_policy',v_policy);
  v_draft:=public.local_crm_process_draft_save(p_token,v_revision,v_process,null,null,v_new_graph);
  v_version:=(v_draft->>'version_id')::uuid;
  v_revision:=public.local_crm_publish_process(p_token,(v_draft->>'configuration_revision')::bigint,v_version);
 end if;
 -- Release active positions, then restore submitted stable columns in desired order.
 update private.crm_board_columns set archived_at=clock_timestamp() where board_id=p_board and archived_at is null;
 for v_s in select value from jsonb_array_elements(p_graph->'stages') loop
  v_id:=(v_s->>'id')::uuid; v_col:=(v_columns->>v_id::text)::uuid;
  insert into private.crm_board_columns(board_id,id,name,position,archived_at) values(p_board,v_col,btrim(v_s->>'name'),v_pos,null)
  on conflict(board_id,id) do update set name=excluded.name,position=excluded.position,archived_at=null;
  if v_structural then
   v_new_id:=(v_ids->>v_id::text)::uuid;
   -- Keep existing WIP rules across physical versions, never copy ACL grants.
   if not (v_s->>'is_terminal')::boolean then
    insert into private.crm_wip_rule_stages(rule_id,stage_id)
     select distinct w.rule_id,v_new_id from private.crm_wip_rule_stages w join private.crm_board_stage_map m on m.stage_id=w.stage_id and m.board_id=p_board and m.column_id=v_col
     join private.crm_wip_rules r on r.id=w.rule_id and r.process_id=v_process on conflict do nothing;
   end if;
   insert into private.crm_board_stage_map(board_id,column_id,stage_id) values(p_board,v_col,v_new_id);
  end if;
  v_pos:=v_pos+1;
 end loop;
 if exists(select 1 from private.crm_wip_rule_stages w join private.crm_wip_rules r on r.id=w.rule_id where r.process_id=v_process group by w.rule_id having count(*)>512) then raise exception 'WIP history limit exceeded' using errcode='22023'; end if;
 update private.crm_boards set name=v_name,active=p_active where id=p_board;
 update private.e1_processes set name=v_name where id=v_process;
 -- Keep custom layouts stable and hide newly introduced columns until configured.
 if cardinality(v_new_columns)>0 or cardinality(v_removed)>0 then
  update private.crm_board_views v set column_order=array(select x from unnest(v.column_order) x where x=any(v_incoming)),hidden_columns=array(select distinct x from unnest(v.hidden_columns||v_new_columns) x where x=any(v_incoming)),revision=v.revision+1,updated_at=now() where v.board_id=p_board;
  update private.crm_board_shared_views v set column_order=array(select x from unnest(v.column_order) x where x=any(v_incoming)),hidden_columns=array(select distinct x from unnest(v.hidden_columns||v_new_columns) x where x=any(v_incoming)),revision=v.revision+1,updated_at=now() where v.board_id=p_board;
 end if;
 v_receipt:=private.crm_board_config(p_board)||jsonb_build_object('version_id',v_version,'published',true,'operation_id',p_operation_id,'access_review_required',v_structural);
 v_revision:=private.e1_admin_record(v_actor,'board.configuration.update',p_board::text,v_old,v_receipt);
 v_receipt:=v_receipt||jsonb_build_object('configuration_revision',v_revision::text);
 insert into private.crm_board_configuration_operations(actor_id,operation_id,operation_kind,payload_digest,receipt) values(v_actor,p_operation_id,'update',v_digest,v_receipt);
 return v_receipt;
end;
$$;
revoke all on function public.local_crm_board_configuration_update(text,bigint,uuid,uuid,text,boolean,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.local_crm_board_configuration_update(text,bigint,uuid,uuid,text,boolean,jsonb) to service_role;
