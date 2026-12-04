-- Replace cumulative event_snapshot copies with on-demand, role-scoped history.
-- Intentionally remove every existing Done archive. Existing live tasks, events,
-- file versions, comments, and phase runs are NOT deleted or rewritten.
-- No legacy snapshot compatibility path: all new snapshots use this schema.

CREATE OR REPLACE FUNCTION private.history_stage_allowed(p_user uuid,p_stage text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT p_user IS NOT NULL AND (
   private.user_role(p_user)='superuser'
   OR private.has_permission(p_user,'tasks.view_all')
   OR EXISTS(
     SELECT 1 FROM public.app_roles role
     WHERE role.slug=private.user_role(p_user) AND role.active
       AND (
         p_stage=ANY(role.workflow_columns)
         OR (p_stage LIKE 'styling.%' AND 'manager.styling'=ANY(role.workflow_columns))
         OR (p_stage LIKE 'creator.%' AND 'manager.creator'=ANY(role.workflow_columns))
         OR (p_stage LIKE 'design.%' AND 'manager.design'=ANY(role.workflow_columns))
         OR (p_stage LIKE 'testing.%' AND 'manager.testing'=ANY(role.workflow_columns))
       )
   )
 );
$f$;

-- A transition belongs to the stage it is LEAVING. Asset and other events
-- without a before-status use the most recent preceding stage transition.
CREATE OR REPLACE FUNCTION private.history_event_stage(
 p_task uuid,p_event bigint,p_details jsonb
) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT COALESCE(
   NULLIF(p_details #>> '{before,workflow_stage_id}',''),
   (SELECT NULLIF(previous.details #>> '{after,workflow_stage_id}','')
      FROM public.task_events previous
      WHERE previous.task_id=p_task AND previous.id<p_event
        AND NULLIF(previous.details #>> '{after,workflow_stage_id}','') IS NOT NULL
      ORDER BY previous.id DESC LIMIT 1),
   NULLIF(p_details #>> '{after,workflow_stage_id}',''),
   'intake.todo'
 );
$f$;

CREATE OR REPLACE FUNCTION private.history_stage_at(p_task uuid,p_at timestamptz)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $f$
 SELECT COALESCE(
   (SELECT NULLIF(e.details #>> '{after,workflow_stage_id}','')
     FROM public.task_events e
     WHERE e.task_id=p_task AND e.created_at<=p_at
       AND NULLIF(e.details #>> '{after,workflow_stage_id}','') IS NOT NULL
     ORDER BY e.created_at DESC,e.id DESC LIMIT 1),
   'intake.todo'
 );
$f$;

REVOKE ALL ON FUNCTION private.history_stage_allowed(uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.history_event_stage(uuid,bigint,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.history_stage_at(uuid,timestamptz) FROM PUBLIC,anon,authenticated;

DO $replace_functions$
DECLARE recorder text; gateway text; archive_start integer; archive_end integer;
 history_start integer; history_end integer; section_text text; event_start integer; event_end integer;
 old_insert text; new_insert text;
BEGIN
 SELECT pg_get_functiondef('private.record_workflow_phase(uuid,text,text,text,uuid)'::regprocedure) INTO recorder;
 IF recorder IS NULL THEN RAISE EXCEPTION 'Missing phase recorder'; END IF;
 history_start:=strpos(recorder,E'  select jsonb_build_object(\n   ''events''');
 IF history_start=0 THEN RAISE EXCEPTION 'Unexpected phase recorder: history start missing'; END IF;
 history_end:=strpos(substr(recorder,history_start),'  ) into history_data;');
 IF history_end=0 THEN RAISE EXCEPTION 'Unexpected phase recorder: history end missing'; END IF;
 history_end:=history_start+history_end-1+length('  ) into history_data;');
 recorder:=substr(recorder,1,history_start-1)||substr(recorder,history_end+1);
 old_insert:='run_id,task_id,event_cutoff_id,task_snapshot,file_versions,event_snapshot';
 new_insert:='run_id,task_id,event_cutoff_id,task_snapshot,file_versions';
 IF strpos(recorder,old_insert)=0 THEN RAISE EXCEPTION 'Unexpected phase recorder insert fields'; END IF;
 recorder:=replace(recorder,old_insert,new_insert);
 IF strpos(recorder,'file_data,history_data')=0 THEN RAISE EXCEPTION 'Unexpected phase recorder insert values'; END IF;
 recorder:=replace(recorder,'file_data,history_data','file_data');
 recorder:=replace(recorder,' history_data jsonb;','');
 EXECUTE recorder;

 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO gateway;
 IF gateway IS NULL THEN RAISE EXCEPTION 'Missing CRM gateway'; END IF;

 archive_start:=strpos(gateway,E' elsif p_op=''phase_archive'' then');
 archive_end:=strpos(gateway,E' elsif p_op=''tasks'' then');
 IF archive_start=0 OR archive_end<=archive_start THEN
   RAISE EXCEPTION 'Unexpected phase_archive gateway boundaries';
 END IF;
 gateway:=substr(gateway,1,archive_start-1) || $archive$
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
          private.history_stage_at(sc.task_id,sc.created_at)))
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
$archive$ || substr(gateway,archive_end);

 -- Scope the normal stage activity, history and logs on the server as well.
 history_start:=strpos(gateway,E' elsif p_op in (''task_activity'',''task_history'',''task_logs'') then');
 history_end:=strpos(gateway,E' elsif p_op=''events'' then');
 IF history_start=0 OR history_end<=history_start THEN
   RAISE EXCEPTION 'Unexpected history gateway boundaries';
 END IF;
 section_text:=substr(gateway,history_start,history_end-history_start);
 IF strpos(section_text,'from public.task_events e where e.task_id=requested_task_id')=0 THEN
   RAISE EXCEPTION 'Unexpected history query';
 END IF;
 section_text:=replace(section_text,
  'from public.task_events e where e.task_id=requested_task_id',
  'from public.task_events e where e.task_id=requested_task_id'||E'\n'||
  '    and private.history_stage_allowed(uid,private.history_event_stage(e.task_id,e.id,e.details))');
 gateway:=substr(gateway,1,history_start-1)||section_text||substr(gateway,history_end);

 -- Older event endpoint also needs the same authorization; not only tabs.
 event_start:=strpos(gateway,E' elsif p_op=''events'' then');
 event_end:=strpos(gateway,E' elsif p_op=''rejections'' then');
 IF event_start=0 OR event_end<=event_start THEN
   RAISE EXCEPTION 'Unexpected events gateway boundaries';
 END IF;
 section_text:=substr(gateway,event_start,event_end-event_start);
 IF strpos(section_text,'from public.task_events e where e.task_id=requested_task_id')=0 THEN
   RAISE EXCEPTION 'Unexpected events query';
 END IF;
 section_text:=replace(section_text,
   'from public.task_events e where e.task_id=requested_task_id',
   'from public.task_events e where e.task_id=requested_task_id and private.history_stage_allowed(uid,private.history_event_stage(e.task_id,e.id,e.details))');
 gateway:=substr(gateway,1,event_start-1)||section_text||substr(gateway,event_end);

 -- Legacy global task comments are historical data too.
 event_start:=strpos(gateway,E' elsif p_op=''comments'' then');
 event_end:=strpos(gateway,E' elsif p_op=''add_comment'' then');
 IF event_start=0 OR event_end<=event_start THEN
   RAISE EXCEPTION 'Unexpected comments gateway boundaries';
 END IF;
 section_text:=substr(gateway,event_start,event_end-event_start);
 IF strpos(section_text,'from public.task_comments c where c.task_id=requested_task_id')=0 THEN
   RAISE EXCEPTION 'Unexpected comments query';
 END IF;
 section_text:=replace(section_text,
   'from public.task_comments c where c.task_id=requested_task_id',
   'from public.task_comments c where c.task_id=requested_task_id and private.history_stage_allowed(uid,private.history_stage_at(c.task_id,c.created_at))');
 gateway:=substr(gateway,1,event_start-1)||section_text||substr(gateway,event_end);
 EXECUTE gateway;
END $replace_functions$;

-- This is a deliberate schema break: no backward compatibility for old archives.
ALTER TABLE public.task_phase_snapshots DROP COLUMN event_snapshot;

-- Reset ONLY completed-phase cards. Keep live tasks and all source histories.
DELETE FROM public.task_phase_snapshots;
