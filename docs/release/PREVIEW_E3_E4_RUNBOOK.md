# E3–E4 controlled Preview release runbook

Status: PREPARATION ONLY, 2026-12-08. This runbook and its package do not authorize deployment, branch merges, employee activation, real role grants or any Production change. Separate explicit owner approval is required for rollout. E3 and E4 have separate acceptance gates.

## 1. Verified environment boundary

- Preview project `viyntuqohngjqdtdlnhg` (crm-preview, eu-central-1, Frankfurt, ACTIVE_HEALTHY, PostgreSQL 17.12), latest migration `20261207111909_crm_canonical_board_audience_shared_views`, 28 recorded migrations. Canonical requests: 0; explicit E1 role grants: 0; no WIP or typed-field tables.
- Preview crm-gateway ACTIVE v19, 11 source files, exact bundle SHA-256 `38f9b0936eae19d68367c7522eb0b5d3d681eacd987ac1e492cf09f86a272767`. verify_jwt=false is the existing custom-session contract, not an authorization bypass. SQL must revalidate session and scoped permissions. Other edge functions crm-photo-retention and task-command are not in scope.
- Stable Git refs: main `314889060b4e466fe58e89cfc3ebf76b94185091`, preview and backup/preview-e0-20261207 `b97fd3fc01aedddc432de13987d82bf861fa0b05`. Work branch is 413 commits ahead of preview at original E4 pin. Do not treat all differences as approved release material.
- Production `qdhllupqrjwoyawkkmam` has a different migration baseline (9 recorded restoration migrations, latest 20261204191546). Never apply this Preview package to Production or use a Production URL/key. Incorrect shortened ref was rejected during read-only verification; corrected using list_projects, no write.
- Vercel project crm: stable main latest READY production deployment dpl_5CfsHtopb3yQDt9TEsN2XS9gfH3h at 3148890; stable preview latest READY deployment dpl_5VCP5J54jkWqjBAjpx4eTzptHUQQ at b97fd3f. Git automatically creates isolated nonproduction builds for work/e0-stabilization (latest observed at bbda5ae); these are NOT accepted releases, and may not match the live DB contract. Do not manually promote them or assume their environment bindings from URL/branch alone.
- Baseline security advisor: 47 INFO rls_enabled_no_policy findings (private fail-closed RPC tables included), one WARN extension_in_public. Do not introduce permissive policies simply to silence the advisory. Re-run security/performance advisors after approved migration; compare with baseline. Existing warnings are not evidence of a new regression.
  - https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy
  - https://supabase.com/docs/guides/database/database-linter?lint=0014_extension_in_public

## 2. Immutable source and offline package

Authoritative pins: `PREVIEW_E3_E4_MANIFEST.json`. E3 source 80ecd4f45e520e77e4893e6e1cf39ebaccf17129; E4 source 726b4e41dc7d565aecd9f0bd42632980ccb88885. Manifest identifies all 14 SQL Git blobs and both Gateway source sets, plus live v19 Git blob hashes. E3 is seven candidates: WIP, integration, warnings, stage responsibility, WIP audit, multiple responsibility, completion. E4 is seven: typed fields, required fields, stage access, baseline layout, explicit tabs, typed conditions, groups. E4 requires E3; do not apply E3 twice or E4 independently to v19 baseline.

From a local clone with pinned objects available, assemble with:
```sh
node scripts/prepare-preview-release.mjs /tmp/crm-preview-release
cd /tmp/crm-preview-release
sha256sum -c SHA256SUMS
```
Output directory must not exist. The script makes no deployment/API calls, reads exact Git objects, verifies blob hashes, assembles each phase migration and rollback rehearsal, and reconstructs the exact v19 rollback bundle. It strips only the known E5 onboarding block and checks route counts and selected index hash. Both selective index sources byte-match v19 plus approved WIP dispatch/import and type-only product_suggest narrowing. Nine remaining existing dependency files byte-identical. rpc-errors.ts differs only by safe P0001 business conflict mappings, verified by reverse reconstruction. E3 Gateway 12 files / 15 allowlisted operations; E4 12 files / 19. v19 rollback 11 files. Gateway config unchanged. Bundle source rollback is not DB rollback.

CI checks exact selected bundle Deno typecheck, SHA256SUMS and uploads the offline package with short retention. The frontend is deliberately not packaged or deployed by this script: the source needs its own pinned UI acceptance, including account-lifecycle controls disabled. New E5 creation/activation calls and controls are fail-closed in frontend source (4a792a0/af453e8; f95b977 adds regression test). E5 SQL and Gateway routes excluded; do not mix the full development Gateway with release bundles. Existing role/organization editing paths are distinct from account activation and still server guarded. No real role grants during rehearsal.

## 3. Preflight gates before any write

- [ ] Owner explicitly approves E3 Preview only. Separately approve E4 only after E3 acceptance. Confirm current target project/ref and release window.
- [ ] Latest full CI on chosen source and exact release-package checks green (including E4.5b and frontend release guard). Confirm artifacts' hashes, source pins and phase ordering.
- [ ] Re-read live migrations, Gateway source hashes/config, stable refs, Vercel deployment/environment bindings (do not print secret values) and counts. Stop if unexpected drift, new canonical requests or grants, unknown active users/config changes or mismatching project. Rehearse again if source changes.
- [ ] Confirm fresh recoverable DB backup/export and its restoration procedure for this Preview baseline, including schema, permission catalog, configuration, migration history and data. Prior backup user attestation is not a verified restore test for this release. Record time, method, owner, recovery limits; no paid backup upgrade without consent.
- [ ] Save current Gateway source bundle and previous Vercel deployment ID and environment metadata in protected storage. Confirm ability to restore source without exposing secrets. Confirm no auto promotion, no production deployment or stable merge.
- [ ] Agree isolated synthetic test identities/data and cleanup policy. Do not use real employees or modify existing accounts to exercise grant/activation flows. If isolated authorized identities are unavailable, runtime acceptance remains blocked. Never bypass session or permission checks.

## 4. E3 controlled rollout after approval

1. Confirm E3 migration checksum. Apply exact seven-candidate E3 SQL as one atomic database migration to Preview only; capture actual migration ID and final content in repository. SQL rehearsal is not a recorded migration; never send rehearsal.sql as the migration. Abort on any error or unexpected lock contention.
2. Before exposing the new Gateway, confirm all private canonical tables RLS and no direct app CRUD; anon/authenticated denied canonical public RPCs and private helper calls; no default permissions/rules/seed requests; only intended permission catalog additions and exact expected schema. Validate all 15 route RPC signatures, existing plain request and board RPC compatibility.
3. Deploy exact selective E3 gateway bundle with existing verify_jwt=false and verify 12 files, version and content. Do not deploy full work branch. Verify safe HTTP responses (invalid session, malformed payload, unavailable RPC, scope denial, revision conflict, WIP/approval 409) with approved test data and no real user authentication attempts.
4. Use a protected, pinned E3-compatible frontend build with E5 controls disabled. Do not release an E4 UI to an E3 backend as the accepted configuration. Verify target environment bindings; retain prior preview deployment rollback ID. No production alias/promote.
5. Execute E3 acceptance matrix; record results and residual data. Stop on any failure. E4 does not start before E3 acceptance and separate approval.

## 5. E4 controlled rollout after E3 acceptance and approval

1. Recheck that exact E3 migration and selected E3 gateway are live, and no unexpected drift. Rehearse E4 on E3 state with rollback. Use a fresh checkpoint/export as above.
2. Apply only exact seven-candidate E4 migration, atomically. Capture migration ID and content; verify published-version immutability, defaults, ACLs, field schemas and no grants.
3. Deploy exact selective E4 gateway (19 routes, 12 files). Verify phase compatibility and safe errors. Publish only separately pinned frontend with E5 controls closed and correct preview binding. No production promotion.
4. Run all E3 regressions plus E4 acceptance matrix. No approval solely because compile/CI is green.

## 6. End-to-end acceptance matrix

All execution with approved isolated fixtures only. Record actual actor scope, initial revision, expected denial/result, final revision, history and cleanup. Isolated PostgreSQL CI already covers concurrent races and most SQL paths; browser/runtime gates are still outstanding.

| ID | Scenario | Expected |
|---|---|---|
| A01 | Unauthorized or expired session, wrong scope, direct private CRUD | Fail closed; no data or hidden metadata |
| A02 | Owner creates draft, configures role/scopes and publishes test process | Revision/audit enforced; no implicit grant; published version immutable |
| A03 | Create and idempotent retry with assigned multi-responsibles | One request; same receipt; valid employees only |
| A04 | Concurrent last WIP slot and per-responsible limits | One succeeds; one 409; no partial assignment/event |
| A05 | WIP override with/without explicit permission | Reason and event only for authorized exception |
| A06 | Multi-responsible quorum, stale revision, content edit | Revision conflict; approval invalidation; no automatic transition |
| A07 | Board move, card transition and handoff | Identical canonical guards, scope and audit |
| A08 | Create required fields (false/0 valid, null/blank invalid), replay, version change | Atomic typed create; no hidden metadata; stale version rejected |
| A09 | Stage access widens/narrows, field edit revoked, terminal request | Scoped server authorization; hidden values never returned; terminal read-only |
| A10 | Edit layout, move/reorder fields, delete section, preview roles/stages | Independent forms; no lost values or inaccessible required fields |
| A11 | Typed comparisons, exact decimals, dates, selection, AND/OR | Common AND mandatory, at least one group; generic errors for hidden rules |
| A12 | WIP override when field condition fails; board versus card | No bypass; unchanged request and revision |
| A13 | New process version published; existing request | Old version retains fields, layout and transition rules |
| A14 | E5 account lifecycle and other nonrelease routes | Not exposed by selected gateway; UI controls and client API disabled |
| A15 | Security/performance advisors and stable branches | No new unexpected findings; main and Production remain untouched |

## 7. Rollback and stop conditions

- Before commit: rollback the single transaction; verify schema/counts/migration history match baseline. Actual rehearsal with both phases in one transaction already passed; this proves transactional reversibility, not a post-commit restore.
- After commit but before runtime acceptance: freeze writes and traffic to the new surface. Keep evidence and failed migration IDs. Restore previous frontend deployment and compatible Gateway bundle only after checking DB/API contract. v19 source is byte-exact reconstructible; E3 selected bundle is E4 rollback Gateway. A Gateway rollback alone does not undo changed SQL functions or data.
- Prefer a reviewed forward fix for additive committed schema when safe. Full DB restore to a verified checkpoint only with explicit authorization and known data-loss window; migration history reconciled. No generic DROP script, no destructive down migration, no dropping populated fields/tables and no Production restoration.
- Stop for new grants, security exposure, partial mutations, invalid migration history, unexpected route, stale baseline, unverified credentials/environment, failing smoke or missing rollback ability. Do not auto-merge or auto-deploy on green CI.

## 8. Verification checkpoint

Exact 14 pinned SQL files rehearsed against actual Preview in one transaction with a 3s lock timeout; at E3 and E4 boundaries asserted canonical/e1 private table RLS and no direct anon/authenticated/service_role CRUD, no anon/authenticated public canonical RPC execution or private helper execution by app roles, zero role grants/WIP rules/requests. Final 24 canonical tables, 61 public canonical RPCs, stage access and group schema present. ROLLBACK and independent read confirmed WIP and typed-field structures absent, zero requests and grants. No real sessions or fixtures created in this release rehearsal.
- E4.5a CI 47966156751 complete green (1026 tests, 143 files).
- E4.5b CI 47966940504 isolated grouped SQL completed successfully; final Vitest status must be refreshed before approval.
- Package assembly/Deno gate wired at 687a794; initial run 47967751683 started. Actual package CI and frontend guard acceptance must be verified before rollout.
- Baseline advisors, migration histories, live Gateway and Vercel stable targets read only. No persistent database change, release deployment, stable branch merge, role activation or grant made.


## 9. Final preparation checkpoint (supersedes pending results in section 8)

- E4.5b 47966940504 completed successfully: grouped SQL assertions plus 1028/1028 Vitest tests (143 files), build/typecheck/lint and Deno. No source release failure remaining at that pin.
- 47967751683 Gateway job 147145727480 succeeded: deterministic 46-file package, SHA256SUMS verification, exact selected E3/E4 Deno checks and exact v19 rollback reconstruction. Artifact: https://github.com/kramolla127001/crm/actions/runs/47967751683/artifacts/16125508765 (259029 bytes, 7-day retention). This artifact is the verified SQL/Gateway package, not an installed release or UI build.
- Frontend source pins use respective phase commit, with exactly three reviewed guard files from f95b977. Baseline blobs match both phase snapshots. Manifest frontend section pins originals and replacements, and allowlists tracked frontend archive paths. Use `node scripts/prepare-preview-ui.mjs e3 /tmp/crm-preview-ui-e3` or e4 equivalent; no deployment/credentials. CI 613cee6 adds isolated both-phase build, typecheck and organization API guard test using dummy environment, then includes the two UI source pin records in the package. Final verification of that new gate pending; do not treat backend artifact as complete frontend acceptance.
- Frontend release guard test also queued in 47967962291; build/typecheck/lint passed there, SQL/Vitest pending when checked. No stable merge, cloud migration, account activation/grant, Vercel promotion or manual deployment performed. Git-integration work-branch preview builds already exist; do not confuse with stable Preview.
- Approval remains blocked until exact current release gates and fresh restorable backup are confirmed. Next review completed CI, fix any snapshot packaging failure, verify Preview environment binding without secret disclosure, and request separate E3-only Preview rollout approval. E4 approval after E3 runtime acceptance; Production out of scope.


## 10. Environment verification and backup gate (2026-12-08)

- 47968440392 snapshot E3 build succeeded but typecheck failed with TS2307 in existing tests importing shared Gateway dependencies not present in the frontend archive. 6714a28 fixes the assembly by copying the exact hash-verified selective Gateway source set (including selected index), not weakening typecheck or exposing the E5 routes. Rerun 47968935101 compiled and typechecked E3, then correctly denied account activation but failed because regression expected the grammatically different text "не включено" vs "не включена". Work-branch CI 47967962291 had the same sole Vitest failure (1028 passed, 1 failed). ec7ed5b fixes exact denial-message assertion, retaining the no-RPC assertion; 5802f07 repins the corrected three-file guard overlay for both phases. Application authorization and business SQL unchanged.
- Vercel environment verification read-only: exactly two required public variables per target. Preview URL matches crm-preview, active publishable key matches that project's keys only; production URL and key match crm only. No branch override or additional environment variables in the result. No credential printed or persisted. Existing build protection, actual runtime and fresh final source acceptance still require deployment gates.
- Read-only preview-baseline-report.sql and PREVIEW_BASELINE_EVIDENCE.json (77db023/b77aa69) capture schema object hashes and counts, migration history fingerprint, no data values. Two actual reads match. Counts: 28 migrations, 1 local account, 0 Auth users, 1 process/1 version, 0 requests/boards/legacy tasks/grants, 2 buckets/0 storage object metadata rows. Public/private fingerprint includes 70 relations, 398 columns, 273 constraints, 123 indexes, 146 functions, 18 policies, 24 triggers, 2 schemas; no views at observation. Not a complete backup or row-content proof.
- 3c6af81/cd1f861 offline comparator and tests, db85342 CI. PREVIEW_BACKUP_ACCEPTANCE.md describes local encrypted backup/export and isolated restore, metadata and data validation, platform setting coverage. No connected tool supports listing/downloading backup snapshots; no current plan/backup availability or actual local restore verified. Prior Git backup is not DB backup. Do not request credentials or upload backups to GitHub. No new paid project. No migration, live authentication, user activation or grant.
- Current rollout blocker remains fresh recoverable backup with evidence and corrected full snapshot CI; then explicit E3 Preview authorization and isolated runtime fixtures. E4 separate after E3 acceptance.


## 11. Owner waiver and scope (2026-12-08)

The owner explicitly identified this as a test project and instructed us to ignore application/database backups and continue the development plan. Sections 3, 5, 7–10 and PREVIEW_BACKUP_ACCEPTANCE.md are historical with respect to mandatory backup/restore gates: backup evidence and recovery rehearsal are now OPTIONAL in the test environment. Do not spend further development time on them. Existing artifacts are retained, no backup deletions. The owner accepts the possibility of unrecoverable loss of test data. CI, exact release source verification, target/environment checks, server authorization, transactional integrity and separately approved rollout remain required. This waiver does not authorize Production changes, stable branch merges, employee activation, actual role grants or any destructive operations unrelated to the requested work.

CI 47969399726 release job 147151332281 completed successfully, including both exact frontend snapshots, corrected denial-message regression, baseline comparator and offline package upload. Full work-branch Vitest was still executing at the initial verification. Continue E5 functional development in work/e0-stabilization; the E3/E4 release artifact remains pinned, unaffected by E5 code.
