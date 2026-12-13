-- Global authorization separated from request/board authority.
-- The owner is protected independently of configurable roles. No grant to
-- analytics, products or storage can confer access to a request.
CREATE OR REPLACE FUNCTION private.crm_global_permission_keys()
RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT ARRAY['catalog.view','catalog.create','catalog.edit','catalog.delete','storage.view','storage.manage','analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards','staff.view','profile.edit_self','profile.change_password']::text[];
$$;
REVOKE ALL ON FUNCTION private.crm_global_permission_keys() FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_global_allowed(p_user uuid,p_key text)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT EXISTS(
  SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
  WHERE p.id=p_user AND p.active
  AND p_key=ANY(private.crm_global_permission_keys())
  AND ((p.role='superuser' AND EXISTS(SELECT 1 FROM private.e1_admin_state a WHERE a.singleton AND a.owner_id=p.id))
   OR (NOT r.is_system AND coalesce(
    (SELECT o.allowed FROM private.crm_global_permission_overrides o WHERE o.user_id=p.id AND o.permission_key=p_key),
    EXISTS(SELECT 1 FROM public.app_role_permissions g WHERE g.role_slug=r.slug AND g.permission_key=p_key))))
 );
$$;
REVOKE ALL ON FUNCTION private.crm_global_allowed(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

-- Preserve ALL existing owner permissions; ordinary roles use only supported global keys.
CREATE OR REPLACE FUNCTION private.has_permission(p_uid uuid,p_key text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN private.e1_admin_state a ON a.singleton AND a.owner_id=p.id
 WHERE p.id=p_uid AND p.active AND p.role='superuser')
 OR private.crm_global_allowed(p_uid,p_key);
$$;
CREATE OR REPLACE FUNCTION private.e1_has_explicit_permission(p_token text,p_key text)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT CASE WHEN p_key=ANY(private.crm_global_permission_keys())
 THEN private.crm_global_allowed(private.local_actor(p_token),p_key)
 ELSE EXISTS(SELECT 1 FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id
 JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN private.e1_role_permissions g ON g.role_slug=r.slug
 WHERE a.singleton AND p.id=private.local_actor(p_token) AND p.active AND p.role='superuser' AND g.permission_key=p_key)
 END;
$$;
CREATE OR REPLACE FUNCTION private.crm_can_publish_analytics(p_user uuid,p_kind text)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT private.crm_global_allowed(p_user,'analytics.canonical_view')
 AND private.crm_global_allowed(p_user,CASE p_kind WHEN 'report' THEN 'analytics.publish_reports' WHEN 'dashboard' THEN 'analytics.publish_dashboards' END);
$$;

CREATE OR REPLACE FUNCTION public.local_crm_role_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('slug',r.slug,'name',r.name,'active',r.active,
 'grants',coalesce((SELECT jsonb_agg(jsonb_build_object('key',g.permission_key,'scopes','["all"]'::jsonb,'processes','[]'::jsonb) ORDER BY g.permission_key)
 FROM public.app_role_permissions g WHERE g.role_slug=r.slug AND g.permission_key=ANY(private.crm_global_permission_keys())),'[]'::jsonb))
 ORDER BY r.name,r.slug) FROM public.app_roles r WHERE NOT r.is_system),'[]'::jsonb),
 'operations',coalesce((SELECT jsonb_agg(jsonb_build_object('key',p.key,'label',p.label,'group',p.group_name,'scopes','["all"]'::jsonb)
 ORDER BY array_position(private.crm_global_permission_keys(),p.key)) FROM public.app_permissions p
 WHERE p.key=ANY(private.crm_global_permission_keys())),'[]'::jsonb),
 'processes','[]'::jsonb);
END;
$$;
CREATE OR REPLACE FUNCTION public.local_crm_role_grant_set(p_token text,p_expected_revision bigint,p_role text,p_key text,p_scopes text[],p_processes uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_actor uuid; v_previous boolean; v_allowed boolean; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF NOT EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system AND r.slug NOT IN ('superuser','pending') FOR UPDATE)
 THEN RAISE EXCEPTION 'Protected or unknown role' USING ERRCODE='42501'; END IF;
 IF p_key IS NULL OR NOT(p_key=ANY(private.crm_global_permission_keys()))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key)
 OR p_scopes IS NULL OR p_processes IS NULL OR cardinality(p_processes)<>0
 OR (p_scopes<>ARRAY[]::text[] AND p_scopes<>ARRAY['all']::text[])
 THEN RAISE EXCEPTION 'Only global operations may be assigned to roles' USING ERRCODE='22023'; END IF;
 v_allowed:=cardinality(p_scopes)=1;
 SELECT EXISTS(SELECT 1 FROM public.app_role_permissions WHERE role_slug=p_role AND permission_key=p_key) INTO v_previous;
 IF v_allowed THEN
 INSERT INTO public.app_role_permissions(role_slug,permission_key) VALUES(p_role,p_key) ON CONFLICT DO NOTHING;
 ELSE DELETE FROM public.app_role_permissions WHERE role_slug=p_role AND permission_key=p_key; END IF;
 v_revision:=private.e1_admin_record(v_actor,'crm.global_role_permission.set',p_role||':'||p_key,jsonb_build_object('allowed',v_previous),jsonb_build_object('allowed',v_allowed));
 RETURN jsonb_build_object('configuration_revision',v_revision::text);
END;
$$;
-- Project effective global permissions into the existing current-user contract.
CREATE OR REPLACE FUNCTION public.local_gateway(p_token text, p_op text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid; requested_task_id uuid; cid uuid; record_id uuid; role_result jsonb;
 category_previous public.categories%rowtype;
begin
 uid:=private.local_actor(p_token);
 if uid is null then raise exception 'Сессия истекла или доступ отключён' using errcode='28000'; end if;
 -- Set a scoped identity for legacy business procedures and policies in this transaction.
 perform set_config('request.jwt.claim.sub',uid::text,true);
 -- Block new operations while a task is being permanently deleted.
 if p_op in ('task_command','task_flag_set','asset_command','asset_remove_prepare','asset_remove_finalize') then
  if nullif(p_data->>'task_id','') ~ '^[0-9a-f-]{36}$' then
   if exists(select 1 from private.task_delete_requests d
    where d.task_id=(p_data->>'task_id')::uuid) then
    raise exception 'Заявка удаляется, изменения недоступны' using errcode='40001';
   end if;
  end if;
 end if;
 if p_op='asset_allowed' and p_data->>'mode'='upload' then
  if split_part(p_data->>'path','/',1) ~ '^[0-9a-f-]{36}$' then
   if exists(select 1 from private.task_delete_requests d
    where d.task_id=split_part(p_data->>'path','/',1)::uuid) then
    return jsonb_build_object('ok',false);
   end if;
  end if;
 end if;
 if p_op='me' then
  return (select to_jsonb(p)||jsonb_build_object('login',u.login,
   'permissions',case when p.role='superuser' then '["*"]'::jsonb else
   (select coalesce(jsonb_agg(k ORDER BY k),'[]'::jsonb) from unnest(private.crm_global_permission_keys()) k where private.crm_global_allowed(p.id,k)) end)
  from public.profiles p join public.app_users u on u.id=p.id where p.id=uid);
 elsif p_op='kanban_scroll_update' then
  -- The current authenticated CRM account can update ONLY its own display
  -- preference. This is unrelated to the role-gated profile-edit permission.
  if coalesce(p_data->>'mode','') not in ('columns','page') then
   raise exception 'Недопустимый режим прокрутки Kanban' using errcode='22023';
  end if;
  update public.profiles
   set kanban_scroll_mode=p_data->>'mode'
   where id=uid;
  if not found then
   raise exception 'Профиль не найден' using errcode='42501';
  end if;
  return jsonb_build_object('mode',p_data->>'mode');
 elsif p_op='manager_candidates' then
  -- A separate appointment right never grants broad staff-directory access.
  IF NOT (private.has_permission(uid,'tasks.add_manager')
          OR private.has_permission(uid,'tasks.assign_manager')) THEN
    RAISE EXCEPTION 'Нет прав на список менеджеров' USING errcode='42501';
  END IF;
  RETURN (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id',p.id,'full_name',p.full_name,'role',p.role,'active',p.active
    ) ORDER BY p.full_name),'[]'::jsonb)
    FROM public.profiles p WHERE p.active AND private.has_permission(p.id,'tasks.create')
  );
 elsif p_op='profiles' then
  if not(private.has_permission(uid,'staff.view') or private.has_permission(uid,'employees.manage') or private.has_permission(uid,'employees.manage_sales')) then raise exception 'Недостаточно прав';end if;
  -- Only administrators/security support receive login and account metadata.
  if private.has_permission(uid,'employees.manage')
    or private.has_permission(uid,'employees.manage_sales')
    or private.has_permission(uid,'security.unlock_accounts') then
   return (select coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('login',u.login) order by p.full_name),'[]'::jsonb)
    from public.profiles p join public.app_users u on u.id=p.id);
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
   'id',p.id,'full_name',p.full_name,'role',p.role,
   'active',p.active,'telegram',p.telegram
   ) order by p.full_name),'[]'::jsonb) from public.profiles p);
 elsif p_op='categories' then
  -- Allow access when a role holds a category operation but has not been
  -- separately assigned the directory view key.
  if not (private.has_permission(uid,'categories.view') or
   private.has_permission(uid,'categories.manage') or
   private.has_permission(uid,'categories.create') or
   private.has_permission(uid,'categories.edit_name') or
   private.has_permission(uid,'categories.edit_description') or
   private.has_permission(uid,'categories.edit_instructions') or
   private.has_permission(uid,'categories.edit_deadline') or
   private.has_permission(uid,'categories.edit_route') or
   private.has_permission(uid,'categories.set_active') or
   private.has_permission(uid,'categories.delete')) then
   raise exception 'Недостаточно прав' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.name),'[]'::jsonb) from public.categories c where c.deleted_at is null);
 elsif p_op='phase_archives' then
  -- Archive rows remain visible to their author even after the global task
  -- moves to later stages, but never grant access to unrelated role holders.
  return (
   select coalesce(jsonb_agg(row_data order by captured_at desc),'[]'::jsonb)
   from (
    select s.captured_at,
     jsonb_build_object(
      'run_id',r.id,'task_id',r.task_id,'phase',r.phase,
      'iteration',r.iteration,'assignee_id',r.assignee_id,
      'captured_at',s.captured_at,
      'number',s.task_snapshot->'number',
      'ld_article',s.task_snapshot->'ld_article',
      'priority',s.task_snapshot->'priority',
      'category_id',s.task_snapshot->'category_id'
     ) row_data
    from public.task_phase_runs r
    join public.task_phase_snapshots s on s.run_id=r.id
    join public.tasks t on t.id=r.task_id
    where r.state='done' and exists(
      select 1 from public.app_roles access_role
      where access_role.slug=private.user_role(uid)
        and access_role.active
        and (private.user_role(uid)='superuser' or
          (case r.phase
            when 'styling' then 'styling.done'
            when 'creator' then 'creator.done'
            when 'design' then 'design.done'
            else 'testing.done' end)=any(access_role.workflow_columns))
    )
    order by s.captured_at desc limit 250
   ) visible
  );

 elsif p_op='phase_archive' then
  requested_task_id:=(p_data->>'run_id')::uuid;
  return (
   select (to_jsonb(s)-'file_versions') || jsonb_build_object(
    'phase',r.phase,'iteration',r.iteration,'assignee_id',r.assignee_id,
    'completed_at',r.completed_at,
    'file_versions',(
     select coalesce(jsonb_agg(
       photo.file || jsonb_build_object(
        'file_purged_at',coalesce(av.file_purged_at,
         case when av.id is null then s.captured_at else null end))
       order by photo.n),'[]'::jsonb)
     from jsonb_array_elements(s.file_versions) with ordinality as photo(file,n)
     left join public.asset_versions av
       on av.id=nullif(photo.file->>'version_id','')::uuid
     where (
       (private.has_permission(uid,'files.view_internal')
         and private.has_permission(uid,'files.view_versions'))
       or (private.has_permission(uid,'files.view_design')
         and photo.file->>'kind'='design')
     )
     and (
       private.has_permission(uid,'tasks.view_all')
       or case photo.file->>'kind'
        when 'manager_reference' then private.history_stage_allowed(uid,'intake.todo')
        when 'stylist_reference' then private.history_stage_allowed(uid,'styling.active')
        when 'ai' then (private.history_stage_allowed(uid,'creator.active')
          or private.history_stage_allowed(uid,'creator.review'))
        when 'design' then (private.history_stage_allowed(uid,'design.active')
          or private.history_stage_allowed(uid,'design.review'))
        when 'test_screenshot' then private.history_stage_allowed(uid,'testing.active')
        else false end
     )
    ),
    'event_snapshot',jsonb_build_object(
     'events',case when private.has_permission(uid,'history.view')
      then (select coalesce(jsonb_agg(jsonb_build_object(
        'id',e.id,'action',e.action,'actor_id',e.actor_id,
        'created_at',e.created_at,
        'details',jsonb_strip_nulls(jsonb_build_object(
         'before',jsonb_build_object('status',e.details #>> '{before,status}'),
         'after',jsonb_build_object('status',e.details #>> '{after,status}'),
         'payload',jsonb_build_object(
          'reason',e.details #> '{payload,reason}'),
         'kind',e.details->>'kind','version',e.details->'version'
        ))
       ) order by e.id),'[]'::jsonb)
       from public.task_events e
       where e.task_id=s.task_id and e.id<=coalesce(s.event_cutoff_id,0)
         and e.created_at<=s.captured_at
         and private.history_stage_allowed(uid,
           private.history_event_stage(e.task_id,e.id,e.details)))
      else '[]'::jsonb end,
     'comments',case when private.has_permission(uid,'comments.view')
      then (select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at,c.id),'[]'::jsonb)
       from public.task_comments c where c.task_id=s.task_id
        and c.created_at<=s.captured_at
        and private.history_stage_allowed(uid,
          private.history_stage_at(c.task_id,c.created_at)))
      else '[]'::jsonb end,
     'stage_comments',case when private.has_permission(uid,'comments.view')
      then (select coalesce(jsonb_agg(
        to_jsonb(sc)||jsonb_build_object(
         'photos',coalesce((
           select jsonb_agg(to_jsonb(p) order by p.created_at,p.id)
           from public.task_stage_comment_photos p where p.comment_id=sc.id
         ),'[]'::jsonb))
        order by sc.created_at,sc.id),'[]'::jsonb)
       from public.task_stage_comments sc where sc.task_id=s.task_id
        and sc.created_at<=s.captured_at
        and private.history_stage_allowed(uid,
          private.history_stage_for_comment(sc.task_id,sc.stage_id,sc.created_at)))
      else '[]'::jsonb end
    )
   )
   from public.task_phase_snapshots s
   join public.task_phase_runs r on r.id=s.run_id
   join public.tasks t on t.id=r.task_id
   join public.app_roles role on role.slug=private.user_role(uid) and role.active
   where r.id=requested_task_id and r.state='done'
     and (
       private.has_permission(uid,'tasks.view_all')
       or (private.has_permission(uid,'tasks.view_details')
        and (case r.phase
         when 'styling' then 'styling.done'
         when 'creator' then 'creator.done'
         when 'design' then 'design.done'
         else 'testing.done' end)=any(role.workflow_columns))
     )
  );
 elsif p_op='tasks' then
  return (select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object(
   'category',to_jsonb(c),'initiator',to_jsonb(ip),'creator',to_jsonb(cp),
   'stylist',to_jsonb(sp),'designer',to_jsonb(dp),
   'secondary_manager',to_jsonb(smp),
    'stylist_stage_passed',private.task_passed_stylist(t.id)) order by t.number desc),'[]'::jsonb)
  from (select * from public.tasks t where private.can_view_task(t.id) and (nullif(p_data->>'before_number','') is null or t.number < (p_data->>'before_number')::bigint) order by t.number desc limit 250) t
  left join public.categories c on c.id=t.category_id
  left join public.profiles ip on ip.id=t.created_by
  left join public.profiles cp on cp.id=t.creator_id
  left join public.profiles sp on sp.id=t.stylist_id
  left join public.profiles dp on dp.id=t.designer_id
  left join public.profiles smp on smp.id=t.secondary_manager_id);
 elsif p_op='task' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  -- Permission to open the task card includes its staff and date fields.
  if not private.can_view_task(requested_task_id)
   then raise exception 'Заявка недоступна' using errcode='42501';end if;
  return (select to_jsonb(t)||jsonb_build_object(
   'category',to_jsonb(c),'initiator',to_jsonb(ip),'creator',to_jsonb(cp),
   'stylist',to_jsonb(sp),'designer',to_jsonb(dp),
   'secondary_manager',to_jsonb(smp),
    'stylist_stage_passed',private.task_passed_stylist(t.id))
  from public.tasks t left join public.categories c on c.id=t.category_id
  left join public.profiles ip on ip.id=t.created_by
  left join public.profiles cp on cp.id=t.creator_id
  left join public.profiles sp on sp.id=t.stylist_id
  left join public.profiles dp on dp.id=t.designer_id
  left join public.profiles smp on smp.id=t.secondary_manager_id where t.id=requested_task_id);
 elsif p_op='slots' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return (select coalesce(jsonb_agg(to_jsonb(s) order by s.kind,s.slot_number),'[]'::jsonb) from public.asset_slots s where s.task_id=requested_task_id and s.removed_at is null and private.can_view_slot(s.id));
 elsif p_op='versions' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return (select coalesce(jsonb_agg(
   (to_jsonb(v) - 'file_purge_token' - 'file_purge_claimed_at' - 'file_purge_attempts' - 'file_purge_error')||jsonb_build_object('author_name',author.full_name)
   order by v.version_number desc),'[]'::jsonb)
  from public.asset_versions v join public.asset_slots s on s.id=v.slot_id
  left join public.profiles author on author.id=v.created_by
  where s.task_id=requested_task_id and s.removed_at is null and private.can_view_slot(s.id) and (
   s.current_version_id=v.id or
   (private.has_permission(uid,'files.view_internal') and private.has_permission(uid,'files.view_versions'))
   or private.can_review_asset_versions(s.id)));
 elsif p_op='stylist_conclusions' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  -- Task viewers can read only conclusion text and attribution, not full audit payload.
  if not private.can_view_task(requested_task_id) then
   raise exception 'Заявка недоступна' using errcode='42501';
  end if;
  return (
   select coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,
    'actor_id',e.actor_id,
    'created_at',e.created_at,
    'comment',coalesce(e.details #>> '{payload,comment}',''),
    'cycle',e.details #>> '{after,current_cycle}'
   ) order by e.created_at desc,e.id desc),'[]'::jsonb)
   from public.task_events e
   where e.task_id=requested_task_id and e.action='stylist_review'
  );
 elsif p_op in ('task_activity','task_history','task_logs') then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then
   raise exception 'Заявка недоступна' using errcode='42501';
  end if;
  if p_op='task_history' and not private.has_permission(uid,'history.view') then
   raise exception 'Нет прав на просмотр истории заявки' using errcode='42501';
  end if;
  if p_op='task_logs' and not private.has_permission(uid,'logs.view') then
   raise exception 'Нет прав на просмотр логов заявки' using errcode='42501';
  end if;
  -- A presentation-safe timeline, not the privileged raw audit log.
  -- No full task snapshots, storage paths or session data are exposed.
  return (
   select coalesce(jsonb_agg(jsonb_build_object(
    'id',e.id,'task_id',e.task_id,'actor_id',e.actor_id,
    'action',e.action,'created_at',e.created_at,
    'details',case when p_op='task_activity' then
     jsonb_strip_nulls(jsonb_build_object(
      'before',jsonb_build_object('status',e.details #>> '{before,status}'),
      'after',jsonb_build_object('status',e.details #>> '{after,status}'),
      'payload',jsonb_strip_nulls(jsonb_build_object(
       'reason',case when e.action in ('reject_ai','reject_design','task_flagged','task_unflagged')
         or (e.action in ('cancel','change_status','status_change') and
             e.details #>> '{after,status}'='cancelled')
        then e.details #> '{payload,reason}' else null end
      ))
     ))
    else jsonb_strip_nulls(jsonb_build_object(
     'before',jsonb_build_object('status',e.details #>> '{before,status}'),
     'after',jsonb_build_object('status',e.details #>> '{after,status}'),
     'payload',jsonb_strip_nulls(jsonb_build_object(
    'reason',e.details #> '{payload,reason}',
    'comment',e.details #> '{payload,comment}',
    'notes',e.details #> '{payload,notes}',
    'status',e.details #> '{payload,status}',
    'deadline_at',e.details #> '{payload,deadline_at}',
    'started_at',e.details #> '{payload,started_at}',
    'completed_at',e.details #> '{payload,completed_at}',
    'ld_article',e.details #> '{payload,ld_article}',
    'description',e.details #> '{payload,description}',
    'priority',e.details #> '{payload,priority}',
    'creator_id',e.details #> '{payload,creator_id}',
    'stylist_id',e.details #> '{payload,stylist_id}',
    'designer_id',e.details #> '{payload,designer_id}',
    'used_main',e.details #> '{payload,used_main}',
    'slot_ids',e.details #> '{payload,slot_ids}',
    'required',e.details #> '{payload,required}',
    'checked',e.details #> '{payload,checked}',
    'product_url',e.details #> '{payload,product_url}',
    'category_id',e.details #> '{payload,category_id}',
    'bypass_reason',e.details #> '{payload,bypass_reason}'
     )),
     'kind',e.details->>'kind',
     'version',e.details->'version',
     'mode',e.details->>'mode',
     'slot_id',e.details->>'slot_id',
     'category',e.details->>'category',
     'reason',case when e.action='stylist_bypass' then e.details->>'reason' else null end,
     'decision',case when e.action='stylist_bypass' then e.details->>'decision' else null end,
     'cycle',case when e.action='stylist_bypass' then e.details->'cycle' else null end
    )) end
   ) order by e.created_at asc,e.id asc),'[]'::jsonb)
   from public.task_events e where e.task_id=requested_task_id
    and private.history_stage_allowed(uid,private.history_event_stage(e.task_id,e.id,e.details))
    and (p_op<>'task_activity' or e.action='created' or (
      (e.details #>> '{before,status}') is distinct from
       (e.details #>> '{after,status}')
      and ((e.details #>> '{before,status}') is not null
        or (e.details #>> '{after,status}') is not null)
    ))
  );
 elsif p_op='events' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not(private.can_view_task(requested_task_id) and private.has_permission(uid,'history.view')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(
    (to_jsonb(e)-'details'||jsonb_build_object(
      'details',jsonb_strip_nulls(jsonb_build_object(
    'before',jsonb_build_object('status',e.details #>> '{before,status}'),
    'after',jsonb_build_object('status',e.details #>> '{after,status}'),
    'payload',jsonb_build_object('reason',e.details #> '{payload,reason}'),
    'kind',e.details->>'kind',
    'version',e.details->'version',
    'mode',e.details->>'mode'
   ))))
    order by e.created_at desc),'[]'::jsonb)
    from public.task_events e where e.task_id=requested_task_id and private.history_stage_allowed(uid,private.history_event_stage(e.task_id,e.id,e.details)));
 elsif p_op='rejections' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb)
   from public.review_rejections r where r.task_id=requested_task_id and (
   private.has_permission(uid,'analytics.rejections') or
   (private.has_permission(uid,'review.view') and (r.creator_id=uid or r.reviewer_id=uid))));
 elsif p_op='rejections_between' then
  if not private.has_permission(uid,'analytics.rejections') then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb)
  from (select * from public.review_rejections r where
   r.created_at >= (p_data->>'from')::timestamptz and r.created_at < (p_data->>'to')::timestamptz
   and private.can_view_task(r.task_id) order by r.created_at desc limit 5000) r);
 elsif p_op='test_results' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(
    (to_jsonb(r)-'ctr_best'-'ctr_worst') order by r.created_at desc),
    '[]'::jsonb) from public.test_results r where r.task_id=requested_task_id);
 elsif p_op='design_submissions' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not private.can_view_task(requested_task_id) then raise exception 'Недостаточно прав';end if;
  if not (private.has_permission(uid,'files.view_internal') or private.has_permission(uid,'files.view_design')
   or exists(select 1 from public.tasks t where t.id=requested_task_id and t.status='completed')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(d) order by d.created_at desc),'[]'::jsonb) from public.design_submissions d where d.task_id=requested_task_id);
 elsif p_op='comments' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not (private.can_view_task(requested_task_id) and private.has_permission(uid,'comments.view')) then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at asc),'[]'::jsonb) from public.task_comments c where c.task_id=requested_task_id and private.history_stage_allowed(uid,private.history_stage_at(c.task_id,c.created_at)));
 elsif p_op='add_comment' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  if not (private.can_view_task(requested_task_id) and private.has_permission(uid,'comments.write') and
   exists(select 1 from public.tasks t where t.id=requested_task_id and t.status not in ('completed','cancelled'))) then raise exception 'Недостаточно прав';end if;
  insert into public.task_comments(task_id,author_id,body) values(requested_task_id,uid,p_data->>'body') returning id into record_id;
  return jsonb_build_object('id',record_id);
 elsif p_op='task_delete_prepare' then
  return private.task_delete_prepare((p_data->>'task_id')::uuid);
 elsif p_op='task_delete_paths' then
  return private.task_delete_paths((p_data->>'task_id')::uuid,(p_data->>'token')::uuid);
 elsif p_op='task_delete_finalize' then
  return private.task_delete_finalize((p_data->>'task_id')::uuid,(p_data->>'token')::uuid);
 elsif p_op='task_flag_set' then
  return private.set_task_flag(uid,
    nullif(p_data->>'task_id','')::uuid,
    nullif(p_data->>'flagged','')::boolean,
    p_data->>'reason',
    nullif(p_data->>'expected_version','')::integer);
 elsif p_op='task_draft_begin' then
  return private.task_draft_start(uid);
 elsif p_op='task_draft_file_prepare' then
  return private.task_draft_file_prepare(uid,(p_data->>'draft_id')::uuid,
   (p_data->>'file_id')::uuid,p_data->>'filename',p_data->>'mime_type');
 elsif p_op='task_draft_file_complete' then
  return private.task_draft_file_complete(uid,(p_data->>'draft_id')::uuid,
   (p_data->>'file_id')::uuid);
 elsif p_op='task_draft_cleanup_prepare' then
  return private.task_draft_cleanup_prepare(uid,(p_data->>'draft_id')::uuid,
   nullif(p_data->>'file_id','')::uuid);
 elsif p_op='task_draft_cleanup_finalize' then
  return private.task_draft_cleanup_finalize(uid,(p_data->>'draft_id')::uuid,
   nullif(p_data->>'file_id','')::uuid);
 elsif p_op='task_draft_commit' then
  return private.task_draft_commit(uid,(p_data->>'draft_id')::uuid,
   coalesce(p_data->'payload','{}'::jsonb));
 elsif p_op='task_command' then
  requested_task_id:=case when p_data->>'type'='create' then null
    else nullif(p_data->>'task_id','')::uuid end;
  return public.task_transition(p_data->>'type',requested_task_id,p_data->>'action',coalesce(p_data->'payload','{}'::jsonb));
 elsif p_op='asset_command' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return public.asset_command(requested_task_id,p_data->>'command',coalesce(p_data->'payload','{}'::jsonb));
 elsif p_op='asset_remove_prepare' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return public.asset_remove_prepare(requested_task_id,(p_data->>'slot_id')::uuid);
 elsif p_op='asset_remove_finalize' then
  requested_task_id:=(p_data->>'task_id')::uuid;
  return public.asset_remove_finalize(requested_task_id,(p_data->>'slot_id')::uuid,(p_data->>'token')::uuid);
 elsif p_op='asset_allowed' then
  if p_data->>'mode'='read' then
   return jsonb_build_object('ok',private.can_read_asset(p_data->>'path'));
  elsif p_data->>'mode'='upload' then
   return jsonb_build_object('ok',private.can_upload_asset(p_data->>'path'));
  end if;
  raise exception 'Unknown asset mode';
 elsif p_op='manage_employee' then
  perform public.manage_employee((p_data->>'user_id')::uuid,p_data->>'role',(p_data->>'active')::boolean);
  return jsonb_build_object('ok',true);
 elsif p_op='manage_role' then
  role_result:=public.manage_role(p_data->>'action',p_data->>'slug',p_data->>'name',
    p_data->>'description',(select coalesce(array_agg(x),array[]::text[]) from jsonb_array_elements_text(coalesce(p_data->'permissions','[]'::jsonb)) x),
    coalesce((p_data->>'active')::boolean,true));
  -- The role manager above checks that the active actor is Superuser.
  -- Persist the board layout in this same transaction so either both settings save or neither does.
  -- Personal board visibility is independent of task access grants.
  if p_data->>'action' in ('create','update') and p_data ? 'workflow_columns' then
   if jsonb_typeof(p_data->'workflow_columns') is distinct from 'array'
      or jsonb_array_length(p_data->'workflow_columns')>(select count(*) from public.workflow_column_definitions)
      or exists (
       select 1 from jsonb_array_elements_text(p_data->'workflow_columns') as chosen(id)
       where not exists (
        select 1 from public.workflow_column_definitions d where d.id=chosen.id
       )
      ) or (
       select count(*)<>count(distinct chosen.id)
       from jsonb_array_elements_text(p_data->'workflow_columns') as chosen(id)
      )
   then raise exception 'Некорректный список колонок персональной доски' using errcode='22023'; end if;
   update public.app_roles set workflow_columns=coalesce((
    select array_agg(chosen.id order by chosen.position)
    from jsonb_array_elements_text(p_data->'workflow_columns')
       with ordinality as chosen(id,position)
   ),array[]::text[]) where slug=p_data->>'slug';
   insert into public.role_audit(actor_id,action,subject,detail)
     values(uid,'role.workflow_columns',p_data->>'slug',
       jsonb_build_object('workflow_columns',p_data->'workflow_columns'));
  end if;
  if p_data->>'action' in ('create','update') and p_data ? 'role_category_id' then
   cid:=nullif(p_data->>'role_category_id','')::uuid;
   update public.app_roles set role_category_id=cid where slug=p_data->>'slug';
   if not found then raise exception 'Роль не найдена'; end if;
  end if;
  return role_result;
 elsif p_op='role_categories' then
  if private.user_role(uid)<>'superuser' then raise exception 'Недостаточно прав на просмотр категорий ролей'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(rc) order by rc.sort_order,rc.created_at,rc.id),'[]'::jsonb) from public.role_categories rc);
 elsif p_op='role_category_manage' then
  if private.user_role(uid)<>'superuser' then raise exception 'Только Superuser может управлять категориями ролей'; end if;
  if p_data->>'action'='create' then
   lock table public.role_categories in share row exclusive mode;
   insert into public.role_categories(name,sort_order)
   values(btrim(p_data->>'name'),coalesce((select max(sort_order)+1 from public.role_categories),0))
   returning id into cid;
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role_category.created',cid::text,jsonb_build_object('name',btrim(p_data->>'name')));
   return jsonb_build_object('id',cid);
  elsif p_data->>'action'='rename' then
   cid:=(p_data->>'id')::uuid;
   update public.role_categories set name=btrim(p_data->>'name') where id=cid;
   if not found then raise exception 'Категория ролей не найдена'; end if;
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role_category.renamed',cid::text,jsonb_build_object('name',btrim(p_data->>'name')));
   return jsonb_build_object('id',cid);
  elsif p_data->>'action'='delete' then
   cid:=(p_data->>'id')::uuid;
   delete from public.role_categories where id=cid;
   if not found then raise exception 'Категория ролей не найдена'; end if;
   insert into public.role_audit(actor_id,action,subject)
    values(uid,'role_category.deleted',cid::text);
   return jsonb_build_object('ok',true);
  elsif p_data->>'action'='reorder' then
   -- Accept a complete permutation of existing categories, not arbitrary positions.
   -- Lock serializes simultaneous reorder/create/delete requests.
   lock table public.role_categories in share row exclusive mode;
   if jsonb_typeof(p_data->'ids') is distinct from 'array' then
    raise exception 'Неверный список категорий для сортировки';
   end if;
   if exists (
    select 1 from jsonb_array_elements(p_data->'ids') el(value)
    where jsonb_typeof(el.value) <> 'string'
   ) then
    raise exception 'Неверные идентификаторы категорий';
   end if;
   if jsonb_array_length(p_data->'ids')<>(select count(*) from public.role_categories)
     or (select count(distinct val.id) from jsonb_array_elements_text(p_data->'ids') val(id))
       <>jsonb_array_length(p_data->'ids')
     or exists (
      select 1 from jsonb_array_elements_text(p_data->'ids') val(id)
      where not exists(select 1 from public.role_categories cat where cat.id=val.id::uuid)
     )
   then
    raise exception 'Список категорий изменился: обновите страницу и повторите';
   end if;
   update public.role_categories rc
     set sort_order=ord.position::integer-1
     from jsonb_array_elements_text(p_data->'ids') with ordinality as ord(id,position)
     where rc.id=ord.id::uuid;
   insert into public.role_audit(actor_id,action,subject,detail)
     values(uid,'role_category.reordered','categories',
       jsonb_build_object('ids',p_data->'ids'));
   return jsonb_build_object('ok',true);
  elsif p_data->>'action'='move' then
   if p_data->>'role_slug' in ('superuser','pending') then raise exception 'Системная роль защищена'; end if;
   cid:=nullif(p_data->>'id','')::uuid;
   update public.app_roles set role_category_id=cid where slug=p_data->>'role_slug';
   if not found then raise exception 'Роль не найдена'; end if;
   insert into public.role_audit(actor_id,action,subject,detail)
    values(uid,'role.category_moved',p_data->>'role_slug',jsonb_build_object('role_category_id',cid));
   return jsonb_build_object('ok',true);
  end if;
  raise exception 'Неподдерживаемое действие категории роли';
 elsif p_op='roles' then
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.name),'[]'::jsonb) from public.app_roles r);
 elsif p_op='permissions' then
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.group_name,r.label),'[]'::jsonb) from public.app_permissions r);
 elsif p_op='role_grants' then
  return (select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from public.app_role_permissions r);
 elsif p_op='role_audit' then
  if private.user_role(uid)<>'superuser' then raise exception 'Недостаточно прав';end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb)
    from (select * from public.role_audit order by created_at desc limit 15) r);
 elsif p_op='category_save' then
  cid:=nullif(p_data->>'id','')::uuid;
  if cid is null then
   if not (private.has_permission(uid,'categories.manage') or
           private.has_permission(uid,'categories.create')) then
    raise exception 'Нет прав на создание категории' using errcode='42501';
   end if;
   insert into public.categories(name,description,instructions,deadline_days,route,active)
   values(p_data->>'name',coalesce(p_data->>'description',''),coalesce(p_data->>'instructions',''),
   coalesce((p_data->>'deadline_days')::integer,2),p_data->>'route',coalesce((p_data->>'active')::boolean,true))
   returning id into cid;
  else
   select * into category_previous from public.categories where id=cid and deleted_at is null for update;
   if not found then raise exception 'Категория не найдена' using errcode='22023';end if;
   if not (
     private.has_permission(uid,'categories.manage') or
     private.has_permission(uid,'categories.edit_name') or
     private.has_permission(uid,'categories.edit_description') or
     private.has_permission(uid,'categories.edit_instructions') or
     private.has_permission(uid,'categories.edit_deadline') or
     private.has_permission(uid,'categories.edit_route') or
     private.has_permission(uid,'categories.set_active')
   ) then raise exception 'Нет прав редактировать категорию' using errcode='42501';end if;
   -- For fine-grained roles, reject unauthorized changes even when an old
   -- client submits the entire category record on every save.
   if not private.has_permission(uid,'categories.manage') then
    if coalesce(p_data->>'name','') is distinct from coalesce(category_previous.name,'') and
       not private.has_permission(uid,'categories.edit_name') then
     raise exception 'Нет прав изменять название категории' using errcode='42501';
    end if;
    if coalesce(p_data->>'description','') is distinct from coalesce(category_previous.description,'') and
       not private.has_permission(uid,'categories.edit_description') then
     raise exception 'Нет прав изменять описание категории' using errcode='42501';
    end if;
    if coalesce(p_data->>'instructions','') is distinct from coalesce(category_previous.instructions,'') and
       not private.has_permission(uid,'categories.edit_instructions') then
     raise exception 'Нет прав изменять инструкцию категории' using errcode='42501';
    end if;
    if coalesce((p_data->>'deadline_days')::integer,2) is distinct from category_previous.deadline_days and
       not private.has_permission(uid,'categories.edit_deadline') then
     raise exception 'Нет прав изменять норматив категории' using errcode='42501';
    end if;
    if coalesce(p_data->>'route','') is distinct from coalesce(category_previous.route,'') and
       not private.has_permission(uid,'categories.edit_route') then
     raise exception 'Нет прав изменять маршрут категории' using errcode='42501';
    end if;
    if coalesce((p_data->>'active')::boolean,true) is distinct from category_previous.active and
       not private.has_permission(uid,'categories.set_active') then
     raise exception 'Нет прав изменять активность категории' using errcode='42501';
    end if;
   end if;
   update public.categories set name=p_data->>'name',description=coalesce(p_data->>'description',''),
    instructions=coalesce(p_data->>'instructions',''),
    deadline_days=coalesce((p_data->>'deadline_days')::integer,2),
    route=p_data->>'route',active=coalesce((p_data->>'active')::boolean,true) where id=cid and deleted_at is null;
   if not found then raise exception 'Категория не найдена';end if;
  end if;
  return jsonb_build_object('id',cid);
 elsif p_op='category_delete' then
   if not (private.has_permission(uid,'categories.manage') or private.has_permission(uid,'categories.delete')) then
    raise exception 'Недостаточно прав для удаления категории' using errcode='42501';
   end if;
   cid:=nullif(p_data->>'id','')::uuid;
   if cid is null then raise exception 'Не указан идентификатор категории'; end if;
   -- Archive instead of deleting: existing tasks keep their foreign keys.
   update public.categories
      set deleted_at=now(), active=false
    where id=cid and deleted_at is null;
   if not found then raise exception 'Категория не найдена или уже удалена'; end if;
   return jsonb_build_object('ok',true);
 elsif p_op='staff_create' then
  if not (private.has_permission(uid,'employees.manage') or private.has_permission(uid,'employees.manage_sales'))
    then raise exception 'Недостаточно прав';end if;
  record_id:=private.issue_local_account(lower(btrim(p_data->>'login')),p_data->>'password',
    p_data->>'full_name',coalesce(p_data->>'telegram',''));
  if p_data ? 'telegram_id' then
   if nullif(btrim(coalesce(p_data->>'telegram_id','')),'') is not null
      and btrim(p_data->>'telegram_id') !~ '^[1-9][0-9]{0,19}$' then
    raise exception 'Telegram Id должен содержать от 1 до 20 цифр' using errcode='22023';
   end if;
   update public.app_users set telegram_id=nullif(btrim(p_data->>'telegram_id'),'')
    where id=record_id;
   update public.profiles set telegram_id=nullif(btrim(p_data->>'telegram_id'),'')
    where id=record_id;
  end if;
  if p_data ? 'role' and nullif(p_data->>'role','') is not null then
   perform public.manage_employee(record_id,p_data->>'role',true);
  end if;
  insert into public.role_audit(actor_id,action,subject,detail)
   values(uid,'employee.created',record_id::text,jsonb_build_object('login',lower(p_data->>'login')));
  return jsonb_build_object('id',record_id);
 elsif p_op='reset_password' then
  if private.user_role(uid)<>'superuser' then raise exception 'Только Superuser может сбрасывать чужие пароли'; end if;
  record_id:=(p_data->>'user_id')::uuid;
  if length(coalesce(p_data->>'new_password','')) not between 10 and 256 then raise exception 'Пароль должен содержать от 10 до 256 символов'; end if;
  update public.app_users set password_hash=extensions.crypt(
   encode(extensions.digest(p_data->>'new_password','sha256'),'hex'),extensions.gen_salt('bf',12)),
   password_changed_at=now()
   where id=record_id;
  if not found then raise exception 'Сотрудник не найден';end if;
  update private.app_sessions set revoked_at=now() where user_id=record_id;
  insert into public.role_audit(actor_id,action,subject) values(uid,'employee.password_reset',record_id::text);
  return jsonb_build_object('ok',true);
 elsif p_op='change_password' then
  if not private.has_permission(uid,'profile.change_password') then
   raise exception 'Нет прав на изменение пароля' using errcode='42501';
  end if;
  if length(coalesce(p_data->>'new_password','')) not between 10 and 256 then raise exception 'Пароль должен содержать от 10 до 256 символов';end if;
  if not exists(select 1 from public.app_users u where u.id=uid and
    u.password_hash=extensions.crypt(encode(extensions.digest(coalesce(p_data->>'old_password',''),'sha256'),'hex'),u.password_hash)) then raise exception 'Неверный текущий пароль';end if;
  update public.app_users set password_hash=extensions.crypt(encode(extensions.digest(p_data->>'new_password','sha256'),'hex'),extensions.gen_salt('bf',12)),
   password_changed_at=now() where id=uid;
  update private.app_sessions set revoked_at=now() where user_id=uid and token_digest<>encode(extensions.digest(p_token,'sha256'),'hex');
  return jsonb_build_object('ok',true);
 else
  raise exception 'Unsupported API operation';
 end if;
end $function$;
REVOKE ALL ON FUNCTION public.local_crm_role_admin_get(text),public.local_crm_role_grant_set(text,bigint,text,text,text[],uuid[]),public.local_gateway(text,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_crm_role_admin_get(text),public.local_crm_role_grant_set(text,bigint,text,text,text[],uuid[]),public.local_gateway(text,text,jsonb) TO service_role;
