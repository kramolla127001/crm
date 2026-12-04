-- Attribute cancellation to the actual actor instead of the last assignee.
-- The existing CRM gateway already returns to_jsonb(tasks) for list/detail,
-- so the new field travels through the authorized endpoints automatically.
alter table public.tasks
 add column if not exists cancelled_by uuid references public.profiles(id) on delete set null;

comment on column public.tasks.cancelled_by is
 'Authenticated employee who last changed task status to cancelled; cleared when reopened.';

create or replace function private.capture_task_cancel_actor()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
 if new.status is distinct from old.status then
   new.cancelled_by := case when new.status = 'cancelled' then auth.uid() else null end;
 end if;
 return new;
end;
$$;

drop trigger if exists capture_task_cancel_actor on public.tasks;
create trigger capture_task_cancel_actor
 before update of status on public.tasks
 for each row
 when (old.status is distinct from new.status)
 execute function private.capture_task_cancel_actor();

-- Recover attribution for existing cancelled tasks from their actual
-- cancellation transition, including privileged manual status changes.
update public.tasks t
set cancelled_by = (
 select e.actor_id
 from public.task_events e
 where e.task_id = t.id
   and e.action in ('cancel','change_status','status_change')
   and e.details #>> '{after,status}' = 'cancelled'
 order by e.created_at desc,e.id desc
 limit 1
)
where t.status = 'cancelled';
