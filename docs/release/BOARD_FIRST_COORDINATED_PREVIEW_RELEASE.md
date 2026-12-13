# Coordinated Board-first Preview release — preparation only

## Observed baseline

- Target: branch preview, Supabase crm-preview / viyntuqohngjqdtdlnhg (Frankfurt); Vercel Preview only.
- Production and main are out of scope. Automatic preview deployment remains disabled.
- The migration ledger records all 44 Board-first / board-view / priority migration entries in database order, mapped to exact SQL bytes. Earlier baseline migrations are outside this reconciliation. The original initial-publication SQL and the immediately subsequent invoker fix had shared a single repository path; their recorded bytes are now stored as separate historical files. Do not apply either file again, and do not replay this ledger over the existing database.
- Gateway v35 ACTIVE, verify_jwt=false (existing custom session authentication), bundle checksum 77a28f9c324bdcd37558029d3aeb28792b7533b79e32291a2d1ae9bb0a3d5731. All 13 source filenames exist in both packages. Ten files compare equal as returned source text; index.ts, stylist-library.ts and rpc-errors.ts differ. This is source-text comparison, not independent bundle-byte attestation.
- Last observed Vercel deployment dpl_Ee2Cogz6ki82UtTFup57i16uaCei; no new publication is authorized by this document.

## Release gate

1. Resolve the separately restricted employee lifecycle release using the approved process. Both employee-create and activity-set RPCs remain absent, the frontend flag remains false, and Gateway refuses the operations. Do not use legacy/alternate paths or apply the candidate to circumvent that restriction. Owner decision: active business role and absence of an entry block suffice for activation; working permissions are independent.
2. Finish source integration and verify the exact release commit, manifest, migration ledger and current Preview binding. The ledger is an observation of historical statements, not proof of effective behavior. Any newly required SQL changes need a separately reviewed migration. Preserve the active bound owner and existing role/account/session data.
3. Before any authorized coordinated release, capture the actually deployed Gateway source files and previous Vercel deployment reference for recovery, and identify backward-incompatible RPC contracts. In particular employee profile save now expects values + profile_mirror; old clients may not be compatible. Source code alone is not rollback readiness. If rollback compatibility cannot be established, stop; do not silently restore a less restrictive access model.
4. Only once the complete UI scenario is available and the release boundary is resolved, publish the pinned Gateway package to Preview (all 13 files; keep the existing custom-session verification configuration), then the corresponding frontend commit in one coordinated release window. Verify target, returned deployment identifiers and service status. Do not enable automatic deploys or publish to Production. No intermediate publication for a partial scenario.
5. The user performs functional acceptance via the Preview interface. No additional testing phase is introduced by this runbook. Do not mark the release accepted from source hashes or service status alone.

## Stop / recovery conditions

A mismatched project, stale commit, missing SQL entry, contract mismatch, loss of owner access, or failure of either publication stops the release. Previous frontend and Gateway versions are not assumed compatible with the new database. Recovery must preserve current server authorization, avoid re-running historical migrations, and be selected based on the actual failure; neither a blind downgrade nor a destructive reset is approved. The current task records the release dependencies only, and performs no deployment, account provisioning, SQL execution or functional test.
