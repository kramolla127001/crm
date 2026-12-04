-- One shared intake queue for managers and AI creators.
-- The former creator.queue view duplicated the "К выполнению" heading.
-- Keep existing task rows/statuses and all independent permission checks.
update public.app_roles
set workflow_columns = array_remove(workflow_columns,'creator.queue')
where 'creator.queue'=any(workflow_columns);

-- Creators see manager-created tasks in the SAME general intake column.
update public.app_roles
set workflow_columns = array_prepend('intake.todo',workflow_columns)
where slug='creator' and not 'intake.todo'=any(workflow_columns);

-- Do not reintroduce the obsolete queue when a role is created without a
-- workflow_columns payload (the role editor normally provides one explicitly).
alter table public.app_roles alter column workflow_columns set default ARRAY[
 'intake.todo','styling.queue','styling.active','styling.done',
 'creator.active','creator.review','creator.done',
 'design.queue','design.active','design.review','design.done',
 'testing.queue','testing.active','testing.done',
 'manager.styling','manager.creator','manager.design','manager.testing',
 'global.completed','global.cancelled'
]::text[];

-- Delete only the retired column definition, not any tasks or phase archives.
delete from public.workflow_column_definitions where id='creator.queue';
