create or replace function public.local_crm_board_view_assignments(p_token text,p_board uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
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
 'views',coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'name',v.name) order by v.name,v.id) from private.crm_board_shared_views v where v.board_id=p_board and v.active),'[]'::jsonb));
end;
$$;
revoke all on function public.local_crm_board_view_assignments(text,uuid) from public,anon,authenticated;
grant execute on function public.local_crm_board_view_assignments(text,uuid) to service_role;
