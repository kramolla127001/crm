-- Stable primary-board identity, independent of graph version.
create table private.crm_primary_boards (
 board_id uuid primary key references private.crm_boards(id) on delete cascade,
 process_id uuid not null unique references private.e1_processes(id) on delete restrict
);
alter table private.crm_primary_boards enable row level security;
revoke all on private.crm_primary_boards from public,anon,authenticated,service_role;
-- Adopt only unambiguous exact one-to-one complete mappings.
with candidates as (
 select b.id board_id,v.process_id
 from private.crm_boards b
 join private.crm_board_stage_map m on m.board_id=b.id
 join private.crm_process_stages s on s.id=m.stage_id
 join private.crm_process_versions v on v.id=s.version_id
 join private.e1_processes p on p.id=v.process_id
 group by b.id,b.name,v.process_id,v.id,p.name,v.published_at
 having b.name=p.name and v.published_at is not null
 and count(*)=(select count(*) from private.crm_process_stages x where x.version_id=v.id)
 and count(*)=(select count(*) from private.crm_board_stage_map x where x.board_id=b.id)
 and count(*)=(select count(*) from private.crm_board_columns x where x.board_id=b.id)
 and bool_and(m.column_id=m.stage_id)
), unique_candidates as (
 select *,count(*) over(partition by process_id) pc,count(*) over(partition by board_id) bc from candidates
)
insert into private.crm_primary_boards(board_id,process_id) select board_id,process_id from unique_candidates where pc=1 and bc=1;
