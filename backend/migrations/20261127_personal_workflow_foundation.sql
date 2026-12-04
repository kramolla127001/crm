-- Phase 1 of role-specific Kanban: non-breaking database model.
-- Existing app_roles.kanban_columns and tasks.status remain intact during migration.
create table if not exists public.workflow_column_definitions (
 id text primary key,
 title text not null,
 department text not null check(department in ('global','styling','creator','design','testing','manager')),
 kind text not null check(kind in ('live','archive','aggregate')),
 sort_order int not null
);
insert into public.workflow_column_definitions(id,title,department,kind,sort_order) values
 ('intake.todo','К выполнению','global','live',1),
 ('styling.queue','У стилиста','styling','live',2),
 ('styling.active','В работе','styling','live',3),
 ('styling.done','Готово','styling','archive',4),
 ('creator.queue','У креатора','creator','live',5),
 ('creator.active','В работе','creator','live',6),
 ('creator.review','Проверка/Доработка','creator','live',7),
 ('creator.done','Готово','creator','archive',8),
 ('design.queue','К выполнению','design','live',9),
 ('design.active','В работе','design','live',10),
 ('design.review','Проверка/Доработка','design','live',11),
 ('design.done','Готово','design','archive',12),
 ('testing.queue','К тестированию','testing','live',13),
 ('testing.active','Тестирование','testing','live',14),
 ('manager.styling','У стилиста','manager','aggregate',15),
 ('manager.creator','У креатора','manager','aggregate',16),
 ('manager.design','У дизайнера','manager','aggregate',17),
 ('global.completed','Завершено','global','live',18),
 ('global.cancelled','Отменено','global','live',19)
on conflict(id) do update set title=excluded.title,department=excluded.department,kind=excluded.kind,sort_order=excluded.sort_order;

alter table public.app_roles add column if not exists workflow_columns text[] not null default ARRAY['intake.todo','styling.queue','styling.active','styling.done','creator.queue','creator.active','creator.review','creator.done','design.queue','design.active','design.review','design.done','testing.queue','testing.active','manager.styling','manager.creator','manager.design','global.completed','global.cancelled']::text[];
update public.app_roles set workflow_columns=ARRAY['intake.todo','styling.queue','creator.queue','creator.active','creator.review','creator.done','global.cancelled']::text[] where slug='creator' and is_system;
update public.app_roles set workflow_columns=ARRAY['intake.todo','styling.queue','styling.active','creator.review','styling.done','global.cancelled']::text[] where slug='stylist' and is_system;
update public.app_roles set workflow_columns=ARRAY['design.queue','design.active','design.review','design.done','global.cancelled']::text[] where slug='designer' and is_system;
update public.app_roles set workflow_columns=ARRAY['intake.todo','manager.styling','manager.creator','manager.design','testing.queue','testing.active','global.completed','global.cancelled']::text[] where slug='sales_manager' and is_system;
update public.app_roles set workflow_columns=ARRAY['intake.todo','manager.styling','manager.creator','manager.design','testing.queue','testing.active','global.completed','global.cancelled']::text[] where slug='sales_head' and is_system;
update public.app_roles set workflow_columns=ARRAY['intake.todo','styling.queue','styling.active','styling.done','creator.queue','creator.active','creator.review','creator.done','design.queue','design.active','design.review','design.done','testing.queue','testing.active','manager.styling','manager.creator','manager.design','global.completed','global.cancelled']::text[] where slug='production_head' and is_system;
update public.app_roles set workflow_columns=ARRAY['intake.todo','styling.queue','styling.active','styling.done','creator.queue','creator.active','creator.review','creator.done','design.queue','design.active','design.review','design.done','testing.queue','testing.active','manager.styling','manager.creator','manager.design','global.completed','global.cancelled']::text[] where slug='superuser' and is_system;
update public.app_roles set workflow_columns=ARRAY[]::text[] where slug='pending' and is_system;
update public.app_roles set workflow_columns=ARRAY[]::text[] where slug='technical_specialist' and is_system;

-- Each actual handoff creates a new, independent phase run. A run may be
-- completed without completing the global task, or cancelled mid-stage.
create table if not exists public.task_phase_runs (
 id uuid primary key default gen_random_uuid(),
 task_id uuid not null references public.tasks(id) on delete cascade,
 phase text not null check(phase in ('styling','creator','design','testing')),
 iteration integer not null check(iteration>0),
 assignee_id uuid references public.profiles(id) on delete set null,
 state text not null default 'queued' check(state in ('queued','active','review','rework','done','cancelled')),
 opened_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 completed_at timestamptz,
 completed_by uuid references public.profiles(id) on delete set null,
 unique(task_id,phase,iteration),
 constraint phase_done_timestamp check ((state='done' and completed_at is not null) or state<>'done')
);
create index if not exists task_phase_runs_task_idx on public.task_phase_runs(task_id,phase,iteration desc);
create index if not exists task_phase_runs_actor_idx on public.task_phase_runs(assignee_id,state,updated_at desc);

-- A snapshot binds the exact file VERSION IDs and the event cutoff to a run.
-- Future task events and file replacements cannot alter this frozen payload.
create table if not exists public.task_phase_snapshots (
 run_id uuid primary key references public.task_phase_runs(id) on delete cascade,
 task_id uuid not null references public.tasks(id) on delete cascade,
 captured_at timestamptz not null default now(),
 event_cutoff_id bigint,
 task_snapshot jsonb not null,
 file_versions jsonb not null default '[]'::jsonb,
 event_snapshot jsonb not null default '[]'::jsonb
);
create index if not exists task_phase_snapshots_task_idx on public.task_phase_snapshots(task_id,captured_at desc);

create or replace function private.refuse_phase_snapshot_update()
returns trigger language plpgsql set search_path='' as $$
begin
 raise exception 'Завершённый этап является неизменяемым архивом' using errcode='42501';
end $$;
drop trigger if exists task_phase_snapshots_immutable on public.task_phase_snapshots;
create trigger task_phase_snapshots_immutable before update
 on public.task_phase_snapshots for each row execute function private.refuse_phase_snapshot_update();

-- Private-by-default: task-specific data is returned via an authorized RPC.
revoke all on public.task_phase_runs from public,anon,authenticated;
revoke all on public.task_phase_snapshots from public,anon,authenticated;
revoke all on public.workflow_column_definitions from public,anon,authenticated;
