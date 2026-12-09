# E3–E6 Preview release candidate — blocked, not approved

## Scope and pins

Source: 6bc2e73a91179d61babb5a21cb379a0bb71d3908. Target only: Preview project viyntuqohngjqdtdlnhg, branch preview, baseline b97fd3fc01aedddc432de13987d82bf861fa0b05. Baseline 28 migrations, last 20261207111909; Gateway v19, verify_jwt=false, exact baseline bundle hash recorded in the manifest. Production and main are out of scope. Employee onboarding/activation excluded on both SQL and Gateway sides, UI remains disabled.

## Offline preparation

From a clean full Git checkout with all pinned history, run:

```bash
node scripts/prepare-e3-e6-release-candidate.mjs /tmp/crm-e3-e6-release
cd /tmp/crm-e3-e6-release
sha256sum -c SHA256SUMS
deno check --no-config --no-lock frontend/supabase/functions/crm-gateway/index.ts
```

The assembler only prepares files, does not execute SQL or deploy. Source and manifest guard blobs must match exactly. Do not edit the prepared candidate in place. Candidate SQL bodies are not registered migrations. Rehearsals are explicitly rollback-only, never run in Production. Existing baseline release tooling reconstructs v19 source for contingency; a Gateway rollback is not a schema rollback.

## Release gates

1. Recover GitHub Actions diagnostic access; all required build, TypeScript, lint, Vitest, Deno and disposable SQL suites must pass. Do not waive failed runs based on READY frontend builds. If logs remain inaccessible, independently run the same workflow commands from a full checkout and preserve outputs; owner must explicitly resolve the CI gate.
2. Run offline assembler and checksum/typecheck the exact selected bundle. Check all 24 SQL pins, module/session configuration, E4 baseline reduction, UI guards.
3. Re-read Preview migration ledger and Gateway bundle metadata. Verify environment links without exposing keys. Repeat real-role rollback rehearsal if any baseline/source drift.
4. Review phase dependencies, actual migration registration and safe release ordering with owner. No unapproved account lifecycle changes. Separate explicit approval required before permanent Preview migrations or stable branch merge. Apply only the approved sequence; stop on first failure; verify each migration and compatibility before further changes.
5. On coordinated Preview release, verify authenticated HTTP: roles/scopes, report/library access, revocation, card/history details, SLA, CSV/XLSX download, session switch. Check E3 WIP/multi-responsibility and E4 forms, E5 settings/module/audit, legacy smoke tests. Verify no service keys in frontend or diagnostics.
6. Record exact deployment IDs, migration versions and test results; owner accepts. Only then mark E6 accepted and proceed to E7.

## Current blocker

CI 48318809299 failed without step details. Both job logs returned 404 BlobNotFound. Source comparison and previous rollback SQL/role rehearsals passed, but full checkout assembly and browser acceptance are not verified. No permanent cloud changes authorized.

## Current Preview source and backend preparation

The historical package above remains pinned to pre-correction frontend 6bc2e73. For current Preview use the backend-only manifest PREVIEW_E3_E6_BACKEND_CANDIDATE.json with frontend source 2766ac46fe096ce884c755322ee5dac530b46a7d (subsequent packaging/documentation changes do not change app source). From checkout root: `node scripts/prepare-preview-backend-candidate.mjs /tmp/crm-current-backend`, then `cd /tmp/crm-current-backend && sha256sum -c SHA256SUMS`. This is independent of Git history and emits 24 exact candidate files, 13 selected Gateway files, two rollback-only rehearsals and explicit ordered plan. It does not archive frontend, reconstruct v19, register migrations, or grant deployment approval. Full Vitest and live authenticated acceptance are still required.


## Applied Preview backend — owner approved 2026-12-09

The earlier blocked/not-approved instructions describe pre-release state and are superseded for the **Preview backend only** by PREVIEW_E3_E6_APPLIED.json. The 24 candidates were registered together as migration 20261209154814 (29 total) and crm-gateway v20 ACTIVE. Do not rerun the previous 28-migration rehearsal/package against the live populated Preview; use a disposable baseline for replay. Exact SQL matches the migration ledger. Production remains out of scope. Real HTTPS smoke passed 19/19 with temporary sessions; fixture records retained and sessions revoked. Frontend deployment and browser acceptance remain blocked by vercel.json source-pin mismatch in Vercel (full Vitest passed); current-package check moved before framework build to diagnose. No source integrity check removed. Do not mark E6 accepted until browser and mutation checks complete.


Vercel compact JSON normalization is accepted only via explicit build-runner option when reconstruction matches the original exact source pin. For manual acceptance see PREVIEW_UAT_E3_E6.md.
