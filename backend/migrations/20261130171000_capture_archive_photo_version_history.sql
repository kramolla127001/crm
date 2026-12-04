-- Preserve all historical versions (not only current_version_id) when a
-- department finishes. This does not change file bytes or workflow state.
-- The snapshot continues to contain only data known at captured_at.
CREATE OR REPLACE FUNCTION private.record_workflow_phase(p_task_id uuid, p_previous text, p_current text, p_action text, p_actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 t public.tasks%rowtype;
 next_phase text;
 next_state text;
 previous_phase text;
 archive_phase text;
 archive_assignee uuid;
 run_row public.task_phase_runs%rowtype;
 current_run uuid;
 new_iteration integer;
 file_data jsonb;
 history_data jsonb;
 event_cursor bigint;
begin
 select * into t from public.tasks where id=p_task_id;
 if not found then return; end if;
 -- Determine active work without reusing the same 'done' archive.
 next_phase:=case
  when p_current='stylist' then 'styling'
  when p_current in ('in_progress','review','rework') then 'creator'
  when p_current in ('design','design_review','design_rework') then 'design'
  when p_current='ready' then
   case when (select c.route from public.categories c where c.id=t.category_id)='design'
    then 'design' else 'testing' end
  when p_current='testing' then 'testing'
  else null end;
 previous_phase:=case
  when p_previous='stylist' then 'styling'
  when p_previous in ('in_progress','review','rework') then 'creator'
  when p_previous in ('design','design_review','design_rework') then 'design'
  when p_previous='ready' then
   case when (select c.route from public.categories c where c.id=t.category_id)='design'
    then 'design' else 'testing' end
  when p_previous='testing' then 'testing'
  else null end;
 -- Completion is explicit and never inferred from a task appearing somewhere
 -- in another employee's personalized board.
 archive_phase:=case
  when p_action='finish_stylist' or (p_previous='stylist' and p_current='in_progress') then 'styling'
  when p_action='approve_ai' or (p_previous='review' and p_current='ready') then 'creator'
  when p_action='approve_design' or (p_previous='design_review' and p_current='completed') then 'design'
  when p_action='finish_test' or (p_previous='testing' and p_current='completed') then 'testing'
  else null end;
 if archive_phase is not null then
  archive_assignee:=case archive_phase
   when 'styling' then t.stylist_id when 'creator' then t.creator_id
   when 'design' then t.designer_id else coalesce(t.manager_id,t.created_by) end;
  select * into run_row from public.task_phase_runs
   where task_id=t.id and phase=archive_phase and state not in ('done','cancelled')
   order by iteration desc limit 1 for update;
  if not found then
   select coalesce(max(iteration),0)+1 into new_iteration
    from public.task_phase_runs where task_id=t.id and phase=archive_phase;
   insert into public.task_phase_runs(task_id,phase,iteration,assignee_id,state,completed_at,completed_by)
    values(t.id,archive_phase,new_iteration,archive_assignee,'done',now(),p_actor)
    returning * into run_row;
  else
   update public.task_phase_runs set
    state='done',assignee_id=coalesce(assignee_id,archive_assignee),
    completed_at=now(),completed_by=p_actor,updated_at=now()
    where id=run_row.id returning * into run_row;
  end if;
  select max(e.id) into event_cursor from public.task_events e where e.task_id=t.id;
  select coalesce(jsonb_agg(jsonb_build_object(
   'slot_id',slot.id,'kind',slot.kind,'version_id',v.id,
   'path',v.storage_path,'filename',v.filename,
   'version_number',v.version_number,'created_at',v.created_at,
   'created_by',v.created_by,'is_current',(v.id=slot.current_version_id))
   order by slot.kind,slot.slot_number,v.version_number),'[]'::jsonb)
   into file_data
   from public.asset_slots slot
   join public.asset_versions v on v.slot_id=slot.id and v.created_at<=now()
   where slot.task_id=t.id and slot.removed_at is null
    and slot.current_version_id is not null;
  select jsonb_build_object(
   'events',coalesce((
    select jsonb_agg(jsonb_build_object(
     'id',e.id,'action',e.action,'actor_id',e.actor_id,
     'created_at',e.created_at,'details',e.details
    ) order by e.id) from public.task_events e where e.task_id=t.id
   ),'[]'::jsonb),
   'comments',coalesce((
    select jsonb_agg(to_jsonb(c) order by c.created_at,c.id)
    from public.task_comments c where c.task_id=t.id
   ),'[]'::jsonb),
   'stage_comments',coalesce((
    select jsonb_agg(to_jsonb(sc) || jsonb_build_object('photos',coalesce((
     select jsonb_agg(to_jsonb(p) order by p.created_at,p.id)
     from public.task_stage_comment_photos p where p.comment_id=sc.id
    ),'[]'::jsonb)) order by sc.created_at,sc.id)
    from public.task_stage_comments sc where sc.task_id=t.id
   ),'[]'::jsonb)
  ) into history_data;
  insert into public.task_phase_snapshots(
   run_id,task_id,event_cutoff_id,task_snapshot,file_versions,event_snapshot
  ) values(
   run_row.id,t.id,event_cursor,
   to_jsonb(t)||jsonb_build_object(
    'archived_phase',archive_phase,'archive_status',p_previous,
    'archive_iteration',run_row.iteration,'archived_by',p_actor),
   file_data,history_data
  ) on conflict(run_id) do nothing; -- Never rewrite an existing snapshot.
 end if;

 if p_current='cancelled' then
  update public.task_phase_runs set state='cancelled',updated_at=now()
   where task_id=t.id and state not in ('done','cancelled');
  return;
 end if;
 if next_phase is null then return; end if;
 next_state:=case
  when p_current='stylist' then case when t.workflow_stage_id='styling.active' then 'active' else 'queued' end
  when p_current='in_progress' then case when t.creator_id is null then 'queued' else 'active' end
  when p_current in ('review','design_review') then 'review'
  when p_current in ('rework','design_rework') then 'rework'
  when p_current in ('ready') then 'queued'
  else 'active' end;
 -- If the stage changes with a management override, close earlier unfinished
 -- run as cancelled instead of mistakenly preserving it as an active archive.
 if previous_phase is not null and previous_phase<>next_phase
    and previous_phase is distinct from archive_phase then
  update public.task_phase_runs set state='cancelled',updated_at=now()
   where task_id=t.id and phase=previous_phase
    and state not in ('done','cancelled');
 end if;
 select id into current_run from public.task_phase_runs
  where task_id=t.id and phase=next_phase and state not in ('done','cancelled')
  order by iteration desc limit 1 for update;
 if current_run is null then
  select coalesce(max(iteration),0)+1 into new_iteration
   from public.task_phase_runs where task_id=t.id and phase=next_phase;
  insert into public.task_phase_runs(task_id,phase,iteration,assignee_id,state)
   values(t.id,next_phase,new_iteration,
    case next_phase when 'styling' then t.stylist_id
     when 'creator' then t.creator_id when 'design' then t.designer_id
     else coalesce(t.manager_id,t.created_by) end,
    next_state);
 else
  update public.task_phase_runs set state=next_state,updated_at=now(),
    assignee_id=case next_phase when 'styling' then t.stylist_id
       when 'creator' then t.creator_id when 'design' then t.designer_id
       else coalesce(t.manager_id,t.created_by) end
   where id=current_run;
 end if;
end $function$;

-- One-time repair for older immutable snapshots that omitted versions already
-- present when they were captured. The original snapshot/task/event data and
-- every originally captured file record remain intact. Do not include slots
-- not present at capture, or any version created after captured_at.
-- This migration holds an exclusive table lock during the narrowly scoped
-- correction so no concurrent writer can bypass immutability.
lock table public.task_phase_snapshots in access exclusive mode;
alter table public.task_phase_snapshots disable trigger task_phase_snapshots_immutable;
with missing as (
 select snap.run_id,
  coalesce(jsonb_agg(jsonb_build_object(
   'slot_id',slot.id,'kind',slot.kind,'version_id',v.id,
   'path',v.storage_path,'filename',v.filename,
   'version_number',v.version_number,'created_at',v.created_at,
   'created_by',v.created_by,'is_current',false)
   order by slot.kind,slot.slot_number,v.version_number),'[]'::jsonb) extra
 from public.task_phase_snapshots snap
 join lateral jsonb_array_elements(snap.file_versions) captured on true
 join public.asset_slots slot on slot.id::text=captured.value->>'slot_id'
 join public.asset_versions v on v.slot_id=slot.id and v.created_at<=snap.captured_at
 where not exists (
  select 1 from jsonb_array_elements(snap.file_versions) old
  where old->>'version_id'=v.id::text
 )
 group by snap.run_id
)
update public.task_phase_snapshots snap set
 file_versions=(
   select coalesce(jsonb_agg(
    case when jsonb_typeof(old.value)='object' then
      old.value||jsonb_build_object('is_current',true)
     else old.value end order by old.ordinality),'[]'::jsonb)
   from jsonb_array_elements(snap.file_versions) with ordinality old(value,ordinality)
 )||missing.extra
from missing where snap.run_id=missing.run_id and jsonb_array_length(missing.extra)>0;
alter table public.task_phase_snapshots enable trigger task_phase_snapshots_immutable;
