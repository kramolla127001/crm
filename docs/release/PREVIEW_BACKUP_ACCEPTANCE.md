# Preview backup and recovery acceptance

Status: BLOCKED pending actual backup/restore evidence. No cloud restore, new project, billable resource or account activation is authorized here.

## Verified baseline 2026-12-08

Only source project: crm-preview, ref viyntuqohngjqdtdlnhg, Frankfurt, PostgreSQL 17.12. Production ref qdhllupqrjwoyawkkmam is excluded.
- 28 migrations; last 20261207111909.
- 1 local account, 0 Supabase Auth users, 1 process / 1 version, 0 canonical requests, 0 boards, 0 legacy tasks and 0 explicit E1 role grants.
- 2 Storage buckets, 0 object metadata rows. Recheck before export; this count is not a storage file integrity check.
- `PREVIEW_BASELINE_EVIDENCE.json` is read-only evidence, not a backup. `preview-baseline-report.sql` fingerprints public/private schema definitions, constraints, indexes, policies, triggers, functions, owners/ACLs and migration IDs; counts selected tables without emitting values. The same query was run twice and matched.
- No available connected backup listing/download or point-in-time restore action. The connector's restore_project operation restores a paused project, not a backup. Neither plan/backup availability nor a restorable backup file was verified. Do not equate project health or prior Git backup with DB recovery.
- Vercel Preview and Production URL and public-key matches verified against their respective Supabase projects, no cross-match or branch-specific override. No secrets retained; metadata check only, not a browser session smoke test.

## A. Existing dashboard backup or local logical export

Use https://supabase.com/dashboard/project/viyntuqohngjqdtdlnhg/database/backups and check latest recoverable point. Do not click restore on the running Preview. If managed backups are unavailable, use a local logical export following the official CLI guide:
https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
https://supabase.com/docs/guides/platform/backups

No plan upgrade or paid clone without approval. Use the existing DB connection credentials locally; never send the password, connection URL, service-role key, session data or backup files through chat, Git, Vercel or CI. Use an encrypted directory outside all repositories, synchronized only to approved protected storage. Check installed CLI syntax with `supabase db dump --help` and `supabase --version`; docs show current --remote syntax, older versions use --db-url. Use direct/session pooler connection from the Preview Connect panel, port 5432, not transaction pooler. Ensure the project ref is exactly viyntuqohngjqdtdlnhg and freeze application/config writes for a consistent multi-file export. Do not reset the DB password as part of this procedure.

For a logical export, preserve roles, schema, data and separate migration history. Also preserve custom changes to managed auth/storage schemas, extension configuration, storage objects if present, Edge Function sources/config and existing secret configuration through the approved backup method. Standard DB backups do not contain storage binaries or all platform settings. Never export secret values into version control. Existing functions v19 rollback bundle is already independently verified; crm-photo-retention and task-command are not part of the E3/E4 release.
- CLI guide's documented `db dump` sequence: role-only; schema; data-only/use-copy; migration history schema and data. For flags/exclusions see the current guide.
- Record UTC start/end, project ref, server and CLI versions, backup format, file sizes and SHA-256 of local backup files, and backup storage location without revealing credentials. Verify no tool failures. A file hash proves file integrity, not restorability.
- Capture read-only baseline report directly before and after the export (below); if migration/schema/count evidence changes, investigate and repeat with a consistent window. No non-sensitive report proves equality of all row contents.

## B. Recovery rehearsal, local only

Use a fresh isolated local Supabase/PostgreSQL environment compatible with the backup and extensions; never point restore commands at Preview or Production. Start in a separate directory with its own local project config and empty DB, no production secrets, integrations, outgoing job execution or public ingress. Follow official local/dashboard restore or CLI migration guide appropriate to backup format:
https://supabase.com/docs/guides/local-development/restoring-downloaded-backup
https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore

Verify that the restore exits cleanly, restores custom schemas, roles, function grants, RLS, triggers, configuration and migration history. Resolve missing extension/managed-schema dependencies, and inspect owner/default ACL differences. Do not weaken policies to make a local restore pass. A restored DB with different platform version/owners may legitimately differ in metadata fingerprints; document and review each difference. Verify row content integrity using local comparison of dumps/rows, without printing personal values. Validate the existing owner account record and permissions locally without attempting authentication with real credentials. Check storage object inventory and required platform settings separately. Do not run live user sessions or role grants for this rehearsal.

From the CRM repo, with psql installed and an explicitly configured local connection (prefer PGHOST/PGPORT/PGUSER/PGDATABASE plus secure local password handling), capture the report:
```powershell
# In PowerShell, confirm these point to the disposable LOCAL restore.
$env:PGHOST = "127.0.0.1"
$env:PGPORT = "<local-db-port>"
$env:PGUSER = "postgres"
$env:PGDATABASE = "postgres"
psql -X -A -t -v ON_ERROR_STOP=1 -f docs/release/preview-baseline-report.sql -o "restored-baseline.json"
if ($LASTEXITCODE -ne 0) { throw "Read-only report failed" }
node scripts/compare-preview-baseline.mjs restored-baseline.json
if ($LASTEXITCODE -ne 0) { throw "Baseline mismatch requires review" }
```
Keep the report outside the repository when possible. The comparator tests metadata and counts only; it does not read backup data or perform restoration. It fails on missing/changed fingerprints and counts, version or migration drift. For cloud source report use separate psql connection securely configured to Preview; verify target before running the read-only SQL. Never paste connection strings into command history or the chat.

## C. Evidence required before rollout approval

Provide only non-sensitive confirmation: backup source ref, backup UTC time/format, file checksum or provider recovery point, local restore successful/failed, metadata comparison result, reviewed differences, storage/platform coverage, and any unresolved issues. Do not provide backup itself or secrets. If no compatible local environment is available, mark restoration unverified; a managed restore into a new cloud project is an alternative only with explicit cost and scope approval. No restore-in-place just to test.

Only after current full release CI, fresh backup/recovery evidence and approved isolated test identities are ready can E3 Preview rollout be explicitly approved. E4 separate after E3 runtime acceptance; no Production changes. No automatic release on success.
