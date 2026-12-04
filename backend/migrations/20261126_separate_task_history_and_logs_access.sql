-- Split history and JSON log access, retaining existing log access for roles
-- that already held history.view; the rights are independently editable.
insert into public.app_permissions(key,label,group_name)
values ('logs.view','Просматривать логи заявки','Обсуждения и история')
on conflict(key) do update set label=excluded.label,group_name=excluded.group_name;

insert into public.app_role_permissions(role_slug,permission_key)
select role_slug,'logs.view' from public.app_role_permissions
where permission_key='history.view'
on conflict do nothing;

-- The stage-navigation feed keeps just status transitions and rework reasons.
-- Separate privileged endpoints return the existing sanitized event stream.
do $split_activity_rights$
declare definition text;
begin
  select pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
    into definition;
  if length(definition)-length(replace(definition,$split_old_0$elsif p_op='task_activity' then$split_old_0$,'')) <> length($split_old_0$elsif p_op='task_activity' then$split_old_0$) then
    raise exception 'Unexpected local_gateway source near branch, refusing migration';
  end if;
  definition:=replace(definition,$split_old_0$elsif p_op='task_activity' then$split_old_0$,$split_new_0$elsif p_op in ('task_activity','task_history','task_logs') then$split_new_0$);
  if length(definition)-length(replace(definition,$split_old_1$  if not private.can_view_task(requested_task_id) then
   raise exception 'Заявка недоступна' using errcode='42501';
  end if;
  -- A presentation-safe timeline$split_old_1$,'')) <> length($split_old_1$  if not private.can_view_task(requested_task_id) then
   raise exception 'Заявка недоступна' using errcode='42501';
  end if;
  -- A presentation-safe timeline$split_old_1$) then
    raise exception 'Unexpected local_gateway source near permission, refusing migration';
  end if;
  definition:=replace(definition,$split_old_1$  if not private.can_view_task(requested_task_id) then
   raise exception 'Заявка недоступна' using errcode='42501';
  end if;
  -- A presentation-safe timeline$split_old_1$,$split_new_1$  if not private.can_view_task(requested_task_id) then
   raise exception 'Заявка недоступна' using errcode='42501';
  end if;
  if p_op='task_history' and not private.has_permission(uid,'history.view') then
   raise exception 'Нет прав на просмотр истории заявки' using errcode='42501';
  end if;
  if p_op='task_logs' and not private.has_permission(uid,'logs.view') then
   raise exception 'Нет прав на просмотр логов заявки' using errcode='42501';
  end if;
  -- A presentation-safe timeline$split_new_1$);
  if length(definition)-length(replace(definition,$split_old_2$'details',jsonb_strip_nulls(jsonb_build_object(
     'before',jsonb_build_object('status',e.details #>> '{before,status}'),$split_old_2$,'')) <> length($split_old_2$'details',jsonb_strip_nulls(jsonb_build_object(
     'before',jsonb_build_object('status',e.details #>> '{before,status}'),$split_old_2$) then
    raise exception 'Unexpected local_gateway source near details_open, refusing migration';
  end if;
  definition:=replace(definition,$split_old_2$'details',jsonb_strip_nulls(jsonb_build_object(
     'before',jsonb_build_object('status',e.details #>> '{before,status}'),$split_old_2$,$split_new_2$'details',case when p_op='task_activity' then
     jsonb_strip_nulls(jsonb_build_object(
      'before',jsonb_build_object('status',e.details #>> '{before,status}'),
      'after',jsonb_build_object('status',e.details #>> '{after,status}'),
      'payload',jsonb_strip_nulls(jsonb_build_object(
       'reason',case when e.action in ('reject_ai','reject_design')
        then e.details #> '{payload,reason}' else null end
      ))
     ))
    else jsonb_strip_nulls(jsonb_build_object(
     'before',jsonb_build_object('status',e.details #>> '{before,status}'),$split_new_2$);
  if length(definition)-length(replace(definition,$split_old_3$'cycle',case when e.action='stylist_bypass' then e.details->'cycle' else null end
    ))
   ) order by e.created_at asc,e.id asc)$split_old_3$,'')) <> length($split_old_3$'cycle',case when e.action='stylist_bypass' then e.details->'cycle' else null end
    ))
   ) order by e.created_at asc,e.id asc)$split_old_3$) then
    raise exception 'Unexpected local_gateway source near details_close, refusing migration';
  end if;
  definition:=replace(definition,$split_old_3$'cycle',case when e.action='stylist_bypass' then e.details->'cycle' else null end
    ))
   ) order by e.created_at asc,e.id asc)$split_old_3$,$split_new_3$'cycle',case when e.action='stylist_bypass' then e.details->'cycle' else null end
    )) end
   ) order by e.created_at asc,e.id asc)$split_new_3$);
  if length(definition)-length(replace(definition,$split_old_4$from public.task_events e where e.task_id=requested_task_id
  );
 elsif p_op='events' then$split_old_4$,'')) <> length($split_old_4$from public.task_events e where e.task_id=requested_task_id
  );
 elsif p_op='events' then$split_old_4$) then
    raise exception 'Unexpected local_gateway source near where, refusing migration';
  end if;
  definition:=replace(definition,$split_old_4$from public.task_events e where e.task_id=requested_task_id
  );
 elsif p_op='events' then$split_old_4$,$split_new_4$from public.task_events e where e.task_id=requested_task_id
    and (p_op<>'task_activity' or e.action='created' or (
      (e.details #>> '{before,status}') is distinct from
       (e.details #>> '{after,status}')
      and ((e.details #>> '{before,status}') is not null
        or (e.details #>> '{after,status}') is not null)
    ))
  );
 elsif p_op='events' then$split_new_4$);
  execute definition;
end;
$split_activity_rights$;
