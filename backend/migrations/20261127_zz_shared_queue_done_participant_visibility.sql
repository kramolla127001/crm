-- Align task-list security, queue visibility, and per-department Done archives.
-- Existing tasks.view_all is the *only* unrestricted read override.
-- Shared queue visibility requires tasks.view_details AND the actual queue column.
-- All other live statuses require tasks.view_own and direct participation.
-- No roles, role grants, columns, or workflow transitions are changed.
CREATE OR REPLACE FUNCTION private.can_view_task(p_task uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = ''
AS $task_read$
 SELECT EXISTS(
   SELECT 1
   FROM public.tasks t
   JOIN public.profiles viewer ON viewer.id=auth.uid() AND viewer.active
   JOIN public.app_roles rights ON rights.slug=viewer.role AND rights.active
   LEFT JOIN public.categories category ON category.id=t.category_id
   WHERE t.id=p_task
   AND (
     private.has_permission(auth.uid(),'tasks.view_all')
     OR (
       private.has_permission(auth.uid(),'tasks.view_own')
       AND auth.uid() IN (
         t.created_by,COALESCE(t.manager_id,t.created_by),
         t.secondary_manager_id,t.creator_id,t.stylist_id,t.designer_id
       )
     )
     OR (
       private.has_permission(auth.uid(),'tasks.view_details')
       AND (
         (t.status='to_do' AND 'intake.todo'=ANY(rights.workflow_columns))
         OR (t.status='in_progress' AND t.creator_id IS NULL
             AND 'intake.todo'=ANY(rights.workflow_columns))
         OR (t.status='stylist' AND t.stylist_id IS NULL
             AND 'styling.queue'=ANY(rights.workflow_columns))
         OR (t.status='ready' AND category.route='design'
             AND 'design.queue'=ANY(rights.workflow_columns))
         OR (t.status='ready' AND category.route<>'design'
             AND 'testing.queue'=ANY(rights.workflow_columns))
       )
     )
   )
 )
$task_read$;

-- The public gateway is the sole authenticated entrypoint to archive data.
-- Preserve its data/redaction logic, replacing only both archive authorization
-- clauses, with guards against drift in the currently deployed gateway.
DO $archive_read$
DECLARE
  definition text;
  old_rules text := $old_rules$elsif p_op='phase_archives' then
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
        or (r.phase='styling' and private.has_permission(uid,'tasks.view_styling_pipeline'))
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
        else 'testing.done' end)=any(role.workflow_columns)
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
       else 'testing.done' end)=any(role.workflow_columns))
    and (private.user_role(uid)='superuser'
      or (private.has_permission(uid,'tasks.view_details')
       and (private.has_permission(uid,'tasks.view_all')
        or (private.has_permission(uid,'tasks.view_own')
         and uid in (r.assignee_id,t.created_by,coalesce(t.manager_id,t.created_by),t.secondary_manager_id))
        or (r.phase='styling' and private.has_permission(uid,'tasks.view_styling_pipeline'))
       )
      )
    )
  );
$old_rules$;
  new_rules text := $new_rules$elsif p_op='phase_archives' then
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
      private.has_permission(uid,'tasks.view_all')
      or (
        private.has_permission(uid,'tasks.view_details')
        and exists(
          select 1 from public.app_roles access_role
          where access_role.slug=private.user_role(uid)
            and access_role.active
            and (case r.phase
              when 'styling' then 'styling.done'
              when 'creator' then 'creator.done'
              when 'design' then 'design.done'
              else 'testing.done' end)=any(access_role.workflow_columns)
        )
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
     and (
       private.has_permission(uid,'tasks.view_all')
       or (
         private.has_permission(uid,'tasks.view_details')
         and (case r.phase
           when 'styling' then 'styling.done'
           when 'creator' then 'creator.done'
           when 'design' then 'design.done'
           else 'testing.done' end)=any(role.workflow_columns)
       )
     )
  );
$new_rules$;
BEGIN
  SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure)
   INTO definition;
  IF POSITION(new_rules IN definition)>0 THEN RETURN; END IF;
  IF POSITION(old_rules IN definition)=0 THEN
    RAISE EXCEPTION 'Unexpected archive gateway; inspect authorization before applying';
  END IF;
  EXECUTE replace(definition,old_rules,new_rules);
END $archive_read$;
