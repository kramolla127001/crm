-- Remove the obsolete per-role status whitelist and its gateway handler.
-- tasks.status and all workflow transition validations are retained.
-- app_roles.workflow_columns determines personalized board columns only.
CREATE OR REPLACE FUNCTION private.can_view_task(p_task uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists (
  select 1
  from public.tasks t
  join public.profiles viewer on viewer.id=auth.uid() and viewer.active
  join public.app_roles role_settings on role_settings.slug=viewer.role and role_settings.active
  where t.id=p_task
   -- Rights and task relationships authorize reads; new workflow_columns
   -- configure the personal Kanban presentation independently.
   and (
    private.has_permission(auth.uid(),'tasks.view_all')
    or (private.has_permission(auth.uid(),'tasks.view_own')
        and auth.uid() in (t.created_by,coalesce(t.manager_id,t.created_by),t.secondary_manager_id,t.creator_id,t.stylist_id,t.designer_id))
    or (private.has_permission(auth.uid(),'tasks.view_queue') and (
      (t.status='to_do' and t.creator_id is null and private.has_permission(auth.uid(),'tasks.claim'))
      or (t.status='stylist' and t.stylist_id is null and private.has_permission(auth.uid(),'styling.claim'))
      or (t.status='review' and t.stylist_id is null
        and t.stylist_reviewed_cycle is distinct from t.current_cycle
        and private.has_permission(auth.uid(),'styling.claim_review')
        and private.has_permission(auth.uid(),'styling.review'))
      or (t.status='design' and t.designer_id is null and private.has_permission(auth.uid(),'design.claim'))))
    or (private.has_permission(auth.uid(),'tasks.view_design')
        and t.ai_approved_at is not null
        and exists (select 1 from public.categories c where c.id=t.category_id and c.route='design')
        and (t.designer_id is null or t.designer_id=auth.uid()))
   )
 )
$function$;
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
   (select coalesce(jsonb_agg(rp.permission_key),'[]'::jsonb) from public.app_role_permissions rp where rp.role_slug=p.role) end)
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
    where r.state='done' and (
      private.user_role(uid)='superuser'
      or (
       private.has_permission(uid,'tasks.view_details') and (
        (private.has_permission(uid,'tasks.view_all'))
        or (private.has_permission(uid,'tasks.view_own')
          and uid in (r.assignee_id,t.created_by,coalesce(t.manager_id,t.created_by),t.secondary_manager_id))
       )
      )
    )
    and (
      private.user_role(uid)='superuser'
      or (
       select (case r.phase
        when 'styling' then 'styling.done'
        when 'creator' then 'creator.done'
        when 'design' then 'design.done'
        else 'global.completed' end)=any(role.workflow_columns)
       from public.app_roles role where role.slug=private.user_role(uid)
      )
    )
    order by s.captured_at desc limit 250
   ) visible
  );
 elsif p_op='phase_archive' then
  requested_task_id:=(p_data->>'run_id')::uuid;
  return (
   select (to_jsonb(s)-'event_snapshot'-'file_versions') || jsonb_build_object(
    'phase',r.phase,'iteration',r.iteration,'assignee_id',r.assignee_id,
    'completed_at',r.completed_at,
    'file_versions',(
      select coalesce(jsonb_agg(photo.file order by photo.n),'[]'::jsonb)
      from jsonb_array_elements(s.file_versions) with ordinality as photo(file,n)
      where private.has_permission(uid,'files.view_internal')
       and private.has_permission(uid,'files.view_versions')
       or (private.has_permission(uid,'files.view_design')
        and photo.file->>'kind'='design')
    ),
    'event_snapshot',jsonb_build_object(
     'events',case when private.has_permission(uid,'history.view')
       then coalesce(s.event_snapshot->'events','[]'::jsonb) else '[]'::jsonb end,
     'comments',case when private.has_permission(uid,'comments.view')
       then coalesce(s.event_snapshot->'comments','[]'::jsonb) else '[]'::jsonb end,
     'stage_comments',case when private.has_permission(uid,'comments.view')
       then coalesce(s.event_snapshot->'stage_comments','[]'::jsonb) else '[]'::jsonb end
    )
   )
   from public.task_phase_snapshots s
   join public.task_phase_runs r on r.id=s.run_id
   join public.tasks t on t.id=r.task_id
   join public.app_roles role on role.slug=private.user_role(uid) and role.active
   where r.id=requested_task_id and r.state='done'
    and (private.user_role(uid)='superuser'
     or (case r.phase when 'styling' then 'styling.done'
       when 'creator' then 'creator.done'
       when 'design' then 'design.done'
       else 'global.completed' end)=any(role.workflow_columns))
    and (private.user_role(uid)='superuser'
      or (private.has_permission(uid,'tasks.view_details')
       and (private.has_permission(uid,'tasks.view_all')
        or (private.has_permission(uid,'tasks.view_own')
         and uid in (r.assignee_id,t.created_by,coalesce(t.manager_id,t.created_by),t.secondary_manager_id))
       )
      )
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
  if not (private.can_view_task(requested_task_id) and private.has_permission(uid,'tasks.view_details'))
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
      'details',e.details #- '{payload,ctr_best}' #- '{payload,ctr_worst}'))
    order by e.created_at desc),'[]'::jsonb)
    from public.task_events e where e.task_id=requested_task_id);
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
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at asc),'[]'::jsonb) from public.task_comments c where c.task_id=requested_task_id);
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
 elsif p_op='task_command' then
  requested_task_id:=nullif(p_data->>'task_id','')::uuid;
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
      or jsonb_array_length(p_data->'workflow_columns')>19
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
alter table public.app_roles drop column if exists kanban_columns;
