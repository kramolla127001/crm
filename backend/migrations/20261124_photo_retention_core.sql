-- Keep seven days of superseded IMAGE FILES, not just seven days from upload.
-- Audit/version rows, uploader identity, reasons, and immutable event history
-- remain in PostgreSQL for as long as the task is retained.
alter table public.asset_versions
 add column if not exists file_purged_at timestamptz,
 add column if not exists file_purge_claimed_at timestamptz,
 add column if not exists file_purge_token uuid,
 add column if not exists file_purge_attempts integer not null default 0,
 add column if not exists file_purge_error text;

comment on column public.asset_versions.file_purged_at is
 'Image bytes were deleted via Supabase Storage API after seven days from replacement; keep this row for audit.';
create index if not exists asset_versions_slot_version_retention_idx
 on public.asset_versions(slot_id,version_number);

create table if not exists private.photo_retention_runs (
 id uuid primary key,
 started_at timestamptz not null default now(),
 finished_at timestamptz,
 claimed integer not null default 0,
 purged integer not null default 0,
 failed integer not null default 0,
 error text
);
alter table private.photo_retention_runs enable row level security;
revoke all on private.photo_retention_runs from public, anon, authenticated;

-- One strong random token for pg_cron -> Edge Function, held only in Vault.
-- Never include its plaintext in a migration, cron command, or application.
do $$
begin
 if not exists (select 1 from vault.secrets where name='crm_photo_retention_cron') then
  perform vault.create_secret(
   replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-',''),
   'crm_photo_retention_cron',
   'Daily protected expiry cleanup of superseded task-photo files'
  );
 end if;
end $$;

-- Public schema is the RPC transport only: these execute exclusively as
-- service_role. Neither anonymous users nor CRM accounts may claim deletions.
create or replace function public.crm_retention_authorize(p_token text)
returns boolean language sql stable security definer set search_path = ''
as $$
 select p_token is not null and length(p_token)>=48 and exists(
  select 1 from vault.decrypted_secrets
  where name='crm_photo_retention_cron' and decrypted_secret=p_token
 );
$$;

-- Claim a bounded batch with skip-locked semantics. A version becomes eligible
-- SEVEN DAYS AFTER THE NEXT VERSION WAS CREATED, not seven days after itself.
-- Never touch the current version, removed slots or any comment attachment.
create or replace function public.crm_retention_claim(p_limit integer default 40)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare claimed jsonb;
begin
 with replacements as materialized (
  select v.id, v.slot_id,
   lead(v.created_at) over (partition by v.slot_id order by v.version_number)
    as replaced_at
  from public.asset_versions v
 ),
 eligible as (
  select v.id
  from public.asset_versions v
  join replacements r on r.id=v.id
  join public.asset_slots s on s.id=v.slot_id
  where s.removed_at is null
    and s.current_version_id is not null
    and s.current_version_id<>v.id
    and r.replaced_at is not null
    and r.replaced_at<=now()-interval '7 days'
    and v.file_purged_at is null
    and (v.file_purge_claimed_at is null or v.file_purge_claimed_at<now()-interval '30 minutes')
  order by r.replaced_at,v.id
  limit least(greatest(coalesce(p_limit,40),1),40)
  for update of v skip locked
 ),
 updated as (
  update public.asset_versions v
  set file_purge_claimed_at=now(),
   file_purge_token=gen_random_uuid(),
   file_purge_attempts=v.file_purge_attempts+1,
   file_purge_error=null
  from eligible e where v.id=e.id
  returning v.id,v.storage_path,v.file_purge_token
 )
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',u.id, 'path',u.storage_path, 'claim_token',u.file_purge_token
  )),'[]'::jsonb) into claimed from updated u;
 return claimed;
end;
$$;

-- Only after a successful Storage.remove() response mark the bytes gone.
-- Failed Storage operations stay claimed until the 30-minute lease expires;
-- daily cron retries them, and the current version can never be finalized.
create or replace function public.crm_retention_finish(
 p_version_id uuid,p_claim_token uuid,p_success boolean,p_failure text default null
)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare changed integer;
begin
 update public.asset_versions v
 set file_purged_at=case when p_success then now() else v.file_purged_at end,
  file_purge_claimed_at=case when p_success then null else v.file_purge_claimed_at end,
  file_purge_token=case when p_success then null else v.file_purge_token end,
  file_purge_error=case when p_success then null
   else left(coalesce(p_failure,'Storage operation unsuccessful'),160) end
 from public.asset_slots s
 where v.id=p_version_id and v.slot_id=s.id
  and s.removed_at is null and s.current_version_id is not null
  and s.current_version_id<>v.id
  and v.file_purged_at is null and v.file_purge_token=p_claim_token;
 get diagnostics changed=row_count;
 return changed=1;
end;
$$;

-- Durable per-run metrics, independent of Edge Function log retention.
create or replace function public.crm_retention_record_run(
 p_id uuid,p_claimed integer,p_purged integer,p_failed integer,
 p_finished boolean,p_error text default null
)
returns void language sql security definer set search_path = ''
as $$
 insert into private.photo_retention_runs(id,claimed,purged,failed,finished_at,error)
 values(p_id,p_claimed,p_purged,p_failed,
  case when p_finished then now() else null end,
  left(p_error,200))
 on conflict(id) do update set
  claimed=excluded.claimed,purged=excluded.purged,failed=excluded.failed,
  finished_at=excluded.finished_at,error=excluded.error;
$$;

-- Explicitly override PostgreSQL's implicit PUBLIC EXECUTE privilege.
revoke all on function public.crm_retention_authorize(text) from public,anon,authenticated;
revoke all on function public.crm_retention_claim(integer) from public,anon,authenticated;
revoke all on function public.crm_retention_finish(uuid,uuid,boolean,text) from public,anon,authenticated;
revoke all on function public.crm_retention_record_run(uuid,integer,integer,integer,boolean,text) from public,anon,authenticated;
grant execute on function public.crm_retention_authorize(text) to service_role;
grant execute on function public.crm_retention_claim(integer) to service_role;
grant execute on function public.crm_retention_finish(uuid,uuid,boolean,text) to service_role;
grant execute on function public.crm_retention_record_run(uuid,integer,integer,integer,boolean,text) to service_role;
