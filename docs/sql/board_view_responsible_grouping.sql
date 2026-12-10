alter table private.crm_board_views drop constraint crm_board_views_group_by_check, add constraint crm_board_views_group_by_check check(group_by in ('none','process','priority','responsible'));
alter table private.crm_board_shared_views drop constraint crm_board_shared_views_group_by_check, add constraint crm_board_shared_views_group_by_check check(group_by in ('none','process','priority','responsible'));
CREATE OR REPLACE FUNCTION public.local_crm_board_cards_filtered(p_token text, p_board uuid, p_column uuid, p_limit integer, p_before bigint, p_search text, p_terminal boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_items jsonb; v_next text; v_search text:=btrim(coalesce(p_search,''));
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_board_visible(p_token,p_board) OR NOT EXISTS(SELECT 1 FROM private.crm_board_columns WHERE board_id=p_board AND id=p_column)
 THEN RAISE EXCEPTION 'Board access denied' USING errcode='42501'; END IF;
 IF length(v_search)>120 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR (p_before IS NOT NULL AND p_before<=0)
 THEN RAISE EXCEPTION 'Invalid card page' USING errcode='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'process_id',q.process_id,'process_name',q.process_name,
 'stage_id',q.stage_id,'stage_name',q.stage_name,'revision',q.revision::text,'terminal',q.terminal,'priority',q.priority,'responsible_group',(select case when count(*)=0 then jsonb_build_object('id','unassigned','name','Без ответственного') when count(*)=1 then jsonb_build_object('id',min(rr.user_id::text),'name',min(pf.full_name)) else jsonb_build_object('id','multiple','name','Несколько ответственных') end from private.crm_request_responsibles rr join public.profiles pf on pf.id=rr.user_id and pf.active where rr.request_id=q.id)) ORDER BY q.number DESC),'[]'::jsonb) INTO v_items
 FROM (SELECT r.id,r.number,r.title,r.process_id,p.name process_name,r.stage_id,s.name stage_name,r.revision,s.is_terminal terminal,r.priority
 FROM private.crm_board_stage_map m JOIN private.crm_requests r ON r.stage_id=m.stage_id
 JOIN private.e1_processes p ON p.id=r.process_id JOIN private.crm_process_stages s ON s.id=r.stage_id AND s.version_id=r.version_id
 WHERE m.board_id=p_board AND m.column_id=p_column AND (p_before IS NULL OR r.number<p_before)
 AND (p_terminal IS NULL OR s.is_terminal=p_terminal)
 AND (v_search='' OR r.number::text=v_search OR strpos(lower(r.title),lower(v_search))>0)
 AND private.crm_has_request_permission(p_token,'tasks.view_details',r.id)
 ORDER BY r.number DESC LIMIT p_limit+1) q;
 IF jsonb_array_length(v_items)>p_limit THEN v_items:=v_items-p_limit;v_next:=v_items->(p_limit-1)->>'number'; END IF;
 RETURN jsonb_build_object('items',v_items,'next_before',v_next);
END;
$function$;
CREATE OR REPLACE FUNCTION public.local_crm_board_view_save_grouped(p_token text, p_board uuid, p_view uuid, p_revision bigint, p_name text, p_search text, p_terminal boolean, p_fields text[], p_shared boolean, p_order uuid[], p_hidden uuid[], p_group text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_saved jsonb; v_actor uuid; v_id uuid; v_old jsonb; v_new jsonb;
begin
 if p_group is null or p_group not in ('none','process','priority','responsible') then raise exception 'Invalid grouping' using errcode='22023'; end if;
 v_saved:=public.local_crm_board_view_save_complete(p_token,p_board,p_view,p_revision,p_name,p_search,p_terminal,p_fields,p_shared,p_order,p_hidden);
 v_actor:=private.local_actor(p_token);
 v_id:=(v_saved->>'id')::uuid;
 if p_shared then
  select to_jsonb(v) into strict v_old from private.crm_board_shared_views v where v.id=v_id and v.board_id=p_board and v.active for update;
  if v_old->>'group_by' is distinct from p_group then
   update private.crm_board_shared_views v set group_by=p_group,revision=revision+1,updated_at=now() where id=v_id returning to_jsonb(v) into v_new;
   perform private.e1_admin_record(v_actor,'board.shared_view.grouping',v_id::text,v_old,v_new);
  else v_new:=v_old; end if;
 else
  select to_jsonb(v) into strict v_old from private.crm_board_views v where v.id=v_id and v.board_id=p_board and v.user_id=v_actor and v.active for update;
  if v_old->>'group_by' is distinct from p_group then
   update private.crm_board_views v set group_by=p_group,revision=revision+1,updated_at=now() where id=v_id returning to_jsonb(v) into v_new;
  else v_new:=v_old; end if;
 end if;
 return v_saved||jsonb_build_object('group_by',v_new->>'group_by','revision',v_new->>'revision','is_default',coalesce((v_new->>'is_default')::boolean,false));
end;
$function$;
