# CRM — Implementation status

Updated 2026-12-07. Critical E0 gates open; E1.1 permission-first foundation started in the work branch. See ADR-001 and latest entries below.

## Owner decisions
Private GitHub on Free, no server-side branch protection (accepted constraint), single owner, AI agents; Vercel URLs match per owner's verification; Docker installed; only free/local recovery environment; leave Preview roles disabled and permissions unchanged; synthetic data allowed only in Preview/local; no production writes or release without explicit approval.

## Baseline and changes
- Production main 314889060b4e466fe58e89cfc3ebf76b94185091 unchanged. Stable preview b97fd3fc01aedddc432de13987d82bf861fa0b05 unchanged.
- backup/preview-e0-20261207 points to original preview, previously verified identical. Independent offline Git bundle still required.
- Work: work/e0-stabilization, PR #3 draft to preview. No merge or force-push. Main hotfix content in five affected files matched preview exactly; merge history still divergent.
- TypeScript optional props: fixed, verified by CI.
- Lint: preserved ASCII control-character rejection with equivalent charCode checks, stable refs for cleanup, memo dependencies. CI for 815234c000ff1200ceda0447e94473df93720079 confirms build, typecheck, lint:quality success; tests were running at time of record. Earlier 4422ad4 run still showed lint failed before final memo correction. No rule disabling.
- Kanban executor: derive role from stable column IDs instead of presentation group, fixes aggregate-column mismatch. Catalog picker: restore contextual no-active-products message. Regression assertions unchanged; final Vitest result pending.
- Vercel non-production deployment of 815234c READY (https://crm-kbb9v4bf1-kramolla1.vercel.app). Edge Function source changes in Git only; not deployed to Supabase.
- Cloud Preview fixture baseline from earlier step: 1 test board, 4 board_requests, 2 products, all IDs prefixed e0000000; no new public.tasks, no active roles except superuser, permissions unchanged. No writes in Supabase in this step.
- Last completed pre-lint CI 47708076486: 857/920 passed, 63 failed; 7 lint errors, 5 warnings. Current code check run 47709365904.
- Local recovery instructions: docs/E0_LOCAL_RESTORE.md, commit 4390c2fe65b8dfd92e997774bc73d13041d080fb.
- Cloud baseline: Preview 25 public/10 private tables, 20 policies, no disabled RLS, 87 SQL functions, 20 user-defined triggers, 16 migration history entries. Production 24 public/7 private tables, 9 migration history entries. Version mismatches not repaired. No complete cloud dump or local restore verified.

## Historical E0 acceptance and next work (superseded by ADR-001 where applicable)
1. E0.1: Git refs verified; offline bundle remains necessary.
2. E0.2: private verified; branch protection unavailable on Free and explicitly accepted. Procedural gate: only work branch edits, no delete/force push to main/preview/backup, PR review and full green checks before merge; preserve offline bundle.
3. E0.3: owner verified URLs; code isolation tests passed previously (5/5); independently verify runtime Network and gateway behavior; reconcile main history after green checks.
4. E0.4: inventory done, local restore/replay and actual encrypted backup outstanding. No cloud history repair, reset, new paid project or credential copying.
5. E0.5: continue reviewing failures by behavior: permission checks, photo approval/archives, upload, workflow transitions, realtime, outdated labels and palette. Do not blanket-update expectations. Legacy brand-specific visual tests require target design decision or documented intentional changes. Browser smoke and negative authorization tests remain; role tests limited by owner decision; use isolated local fixtures for roles without changing Preview.
6. Only mark E0 accepted after verified restore, regression review/green CI, environment smoke and documented exceptions. E1 not started.


## Continuation after owner-confirmed offline backup — 2026-12-07
- Owner explicitly confirmed completion of the local backup and authorized continued development. Treat backup as complete by owner attestation; agent did not independently inspect local backup bytes or execute a local restore in this session. Keep the existing no-production/no-destructive-write constraints.
- Rechecked all four branches. main remains at 314889060b4e466fe58e89cfc3ebf76b94185091. Work branch before today's fixes was ce991f3073af9826dbf7d73ab7042673fbbf1375, 15 commits ahead of preview and zero behind.
- Completed CI 47709561559: build, typecheck, lint passed; 861/920 tests passed, 59 failed (21 failing test files out of 119). Four fewer failures than the pre-stabilization baseline (63).
- Five incremental fixes, no blanket test suppression: 2d5938b (signed image error accessible name), 9b20ae1 (stylist callback without forwarding DOM event), 137910f (library list/grid accessible action and error labels), 300b6da (rework status accessible name), 189f978 (creation photo-cap regression test now checks 23 inputs, accepts 20, uploads 20). Cap 20 confirmed in frontend MAX_CREATION_PHOTOS and Preview private.task_draft_commit. No business limit change.
- Code HEAD 189f97860da38bf9ead6d2a9b82468bda0bc45d8: Vercel non-production READY at https://crm-k21j0yhfc-kramolla1.vercel.app. CI 47717281538, job 146296414875: build, typecheck, lint:quality passed; Vitest still in progress at recording time. Final regression count not yet verified.
- PR #3 remains open, draft, mergeable, targets preview; no merge. No main/preview/backup ref changes in this session. No deployment promotion.
- Read-only Supabase Preview: 0 tasks, 4 board_requests, 4 catalog products, 0 app_permissions. Six checked public RPCs (local_board_action, local_catalog_product_list, local_create_product, local_delete_product, local_update_product, manage_role) deny direct EXECUTE to anon and authenticated; service_role retains EXECUTE. Three Edge Functions active: crm-photo-retention v1, crm-gateway v6, task-command v1. All have verify_jwt=false; custom session/authorization must be verified via negative runtime tests, not inferred from grants. No DB writes, role changes, migration repair or Edge deployment.
- Next: verify current CI, triage remaining regressions (transition planner parity, archive/gallery permissions and event propagation, review history, UI wording/visual contract). Resolve legacy palette expectations separately rather than reverting branding or loosening business rules. E0 still open; E1 not started. Backup verification is owner-attested, not independently witnessed.


## Permission-first direction — 2026-12-07
- User approved proceeding after discussion of replacing hard-coded business roles with configurable permissions. See [ADR-001](ADR-001-permission-first-crm.md) for revised E0/E1 sequencing, full failure group triage, authorization boundaries and release gates. Old roadmap text above is historical; no requirement to repair obsolete role-specific tests before beginning isolated architecture work. No merge with unreviewed safety failures.
- Final CI 47717281538: 879/920 tests passed, 41 failed in 15 files. Build, typecheck and lint successful. This is +18 passing tests from 861/920; no tests disabled.
- E1.1 started: b04e60b adds transitional metadata-only catalog with 83 unique permission keys and fail-closed explicit-grant helper. 5980d7d adds six tests: registry integrity, role-independent behavior, no implicit owner grant in new contract, missing/unknown/absent grants, disabled account/role, no wildcard/prefix grants. Legacy authorization untouched; new helper is not wired to live operations pending backend and scope parity.
- Sources: read-only Production permission metadata (79), four catalog keys in existing Preview migration. No production role assignments, account data or credentials copied.
- Preview read-only checks: zero permission definitions/grants and active non-owner roles, invalid synthetic token rejected, missing actor cannot delete, zero public SECURITY DEFINER functions directly executable by anon/authenticated, 0 canonical tasks and 4 pilot board_requests. No SQL changes. This does not constitute end-to-end authorization proof.
- Next: verify CI for new catalog and tests; finish critical E0 media/archive/session checks; design and test scoped server authorization and explicit administrative recovery; only then replace hard-coded role gates across SQL/Edge/frontend together. Do not copy production mappings or activate legacy roles.


## E1.1 server authorization candidate — 2026-12-07
- Completed CI 47717978113: build/typecheck/lint passed; 885/926 tests passed, 41 legacy failures unchanged; permission-catalog 6/6 passed.
- dfe9ec4: docs/e1/permission-core.candidate.sql is an additive **candidate**, not a cloud migration. Seeds 83 catalog definitions only, no role grants; private task scopes table with composite FK to role grants and RLS; private SECURITY INVOKER operation and task-scope checks resolve session via local_actor. No implicit superuser grant in the new contract, no changes to legacy owner recovery. Exact parity of all 83 keys, labels and groups against frontend catalog checked.
- b73ad1b: docs/e1/permission-core.spec.sql contains 37 assertion cases using a disposable minimal PostgreSQL schema, synthetic users, roles and sessions, and the actual Preview local_actor definition. It tests session validity, inactive roles/accounts, explicit grants, task scope, revocation and object ACLs. Not a complete Supabase replay or HTTP integration test.
- e802c7d: existing GitHub Actions verification job now starts a disposable PostgreSQL 17 container with no external network or published ports and no cloud credentials, runs SQL spec, removes only that CI container. Run 47718884288 started; SQL result not yet verified at record time. Previous CI gates retained.
- Candidate scope values created/assigned/all are separate and have no default grants. Created means immutable initiator; assigned means explicit manager/secondary manager/creator/stylist/designer FK, not the legacy fallback when manager is null. Owner must decide whether team/department scope is required in the first release and confirm this separation before actual migration. No team/process grants in the prototype. Scoped check is only an authorization component; resource state, field policies, transition rules and mutation must be validated in the eventual calling transaction.
- No cloud DDL/DML, role activation, migration history changes, edge deployment, merge or promotion. Do not apply candidate to cloud; verify isolated test and actual Supabase replay, confirm scope semantics, implement controlled owner recovery and server adapters before rollout. E0 critical regression review still open.


## Extended scopes accepted — 2026-12-07
- Owner selected extended scopes. ADR-001 updated with six independently selectable scopes per permission and proposed semantics (explicit department membership, team/department consistency, selected process IDs, default deny).
- Base SQL run 47719058049: isolated SQL step passed after 881b0c3 fixture delimiter fix. Full Vitest result not yet verified at record time.
- Extended candidate 6311cb9, spec b109a6c, CI entry 77163eb: adds team, department and selected process authorization using private tables and active memberships, FK-enforced task context, and per-permission process selection. 26 extra boolean assertions and one FK rejection test; 37 base checks retained. No default grant or cloud migration. Extended CI pending.
- Process identities are provisional until E1.2/E2 canonical process integration. Context-changing mutations, audit and owner-only administration still require implementation. No production/preview database writes, legacy role activation, migration repair, merge or promotion.


## E1.1 protected administration — 2026-12-07
- Extended-scope run 47719342395: build, typecheck, lint:quality and isolated SQL step passed (37 base + 26 extended boolean checks and one FK rejection). Full Vitest result not verified in this step.
- ef55bd2 adds owner-bound admin candidate: protected singleton owner profile, optimistic configuration revision, private audit; owner session and existing superuser compatibility gate. Five scoped task capabilities supported initially. Role/permission mutation replaces just one key and scope/process selection atomically, rejects protected/system roles, and permits explicit revocation; membership mutation changes one relation, no implicit department membership.
- fd6eed2 adds 21 boolean checks + 14 expected-rejection scenarios (including invalid/unbound owner, self-escalation, stale revision, protected role, bad process and audit/ACL checks). f78dee7 integrates these into existing disposable SQL CI. cbffb06 documents assumptions and release blockers in ADR-001.
- CI run 47719698659: build/typecheck/lint verified successful; isolated SQL step completed/success at recording time. No claim of passing new admin assertions until confirmed. Existing Vitest failures remain open.
- No owner binding provisioned, cloud role assignment, cloud DDL/DML, RPC deployment, merge or promotion. Candidate is not a Supabase migration. Crucial integration blocker: writing legacy app_role_permissions on cloud could grant access through old unscoped checks. Keep admin functions internal until replacement/adapters, actual migration replay, recovery and negative end-to-end authorization tests, task-context mutation security, and concurrent legacy admin review. Next: classify operation registry, implement scoped RPC adapter and owner-managed organization/process/context lifecycle, resolve legacy parity, then E1.2 canonical tasks. Existing system owner preserved.


## E1.1 isolated grants and initial gateway slice — 2026-12-07
- Completed baseline CI 47719698659: 885/926 Vitest passed, 41 historical failures unchanged. Build/typecheck/lint and isolated SQL passed. 
- Separate E1 permission assignments from legacy public.app_role_permissions: private.e1_role_permissions with RLS and no direct client/service grants. Updated candidate scope FK, permission helpers, owner administration and fixture references. Shared identity and permission metadata remain. This removes the shared-grant-table risk from the earlier candidate; old paths still require parity review before enabling E1 users.
- Added first service-only scoped read RPC candidate local_e1_task_summary(text,uuid), returns only id/number as text/status, checks current custom session and tasks.view_details scope; uniform denial for missing/inaccessible resource. Added gateway source route e_task_summary with UUID validation and no legacy fallback; missing RPC returns 503. No deployment of Edge changes.
- Added ten grant-isolation/ACL boolean assertions and ten RPC/revocation assertions, including real SET ROLE service_role/anon/authenticated in disposable DB. Existing tests retained. New run 47720182986 build/typecheck/lint passed; SQL completed/success at recording.
- Cloud Preview read-only recheck: legacy grants still 0. No cloud DDL/DML, role activation, Edge deployment, merges, production writes. main ref unchanged; PR #3 remains draft.
- Next: verify current SQL and full CI, add gateway-level contract tests, review legacy route bypass and implement owner-managed task context lifecycle, then scoped writes. Full Supabase replay remains mandatory before rollout. See ADR-001's newest section for revised architecture.


## E1.2 clean data transition — 2026-12-07
- Owner removed the legacy-data compatibility requirement and permitted deletion of unnecessary existing business data. ADR-001 updated (7462a4e). No current need to delete anything; restrict future destructive cutover to reviewed Preview objects, preserve owner/account recovery, backup, secrets and production.
- Previous completed run 47720182986: build/typecheck/lint and isolated SQL passed, 885/926 Vitest, 41 historical failures unchanged.
- d44a4f1: clean target canonical private.crm_requests, process versions/stages with composite FK consistency and immutable published definitions, generic participant relation, revisioned event history. Reuse E1 scope/identity/organization/process catalog, no data backfill. This supersedes the former plan to use public.tasks as canonical storage; old models remain only during isolated transition.
- Added service-only scoped summary and description-edit candidate. Fixed field, no client-chosen permission or arbitrary SQL, validates session/scope/revision/length/nonterminal published state; atomic event logging, no-op is not a new revision. Shared admin-state lock coordinates grant changes; other identity/session/context mutation races need integration validation.
- af23948: 20 boolean assertions, 11 expected rejection tests, three successful RPC result assertions. fb1591e wired to isolated SQL CI 47721474953. SQL step at recording: pending/pending. Do not claim passing until verified. No Edge/UI integration for target requests yet.
- Next: guarded process publication, valid transition graph, creation/listing RPCs, then UI and reviewed Preview cutover. Legacy tests may be replaced only with explicit mapping when the implementation they test is retired; critical security and integrity checks remain mandatory. No cloud changes, data deletions, merge or promotion.


## E2 workflow lifecycle foundation — 2026-12-07
- Previous clean-request CI 47721474953 isolated SQL succeeded. No old data migration required.
- Workflow candidate: graph edges with version-bound FKs and immutability, recursive reachability/finishability, protected audited publication, scoped creation pinned to latest published version and scoped transitions with optimistic concurrency and request events.
- Added universal requests.transition; protected admin now supports tasks.create and requests.transition. Frontend and SQL catalog exact parity verified: 84/84. Creation cannot use assigned scope; created scope currently permits unassigned organizational context only. Per-edge configurable permission/condition gates, process/department assignment policy, idempotency, protected draft editor and list/UI pending. Do not deploy broad transition permission as final authorization.
- Added 16 boolean invariants, 12 expected rejections and 4 explicit operation result assertions. Integrated in isolated CI 47721919502; SQL step in_progress/pending at recording. No claim of passing new suite before verification.
- Candidate and test: docs/e1/workflow-lifecycle.candidate.sql, docs/e1/workflow-lifecycle.spec.sql. ADR-001 updated with assumptions and release blockers. No cloud DDL/DML, deletion, Edge deployment, merge or promotion. Next: verify current CI, configurable transition gates and protected draft CRUD, list/create UI integration.


## E2 transition-specific rules and editor contract — 2026-12-07
- Previous lifecycle run 47721919502: build/typecheck/lint and isolated SQL succeeded. Full Vitest outcome not yet verified in this step.
- Added workflow-transition-rules candidate/spec and workflow-rule-editor candidate/spec. Individual edge grants intersect the request-scoped requests.transition capability. Owner may revoke per-edge grants, including for a published version, with audited configuration revision; no grants by default. Published edge conditions immutable.
- Typed conditions: nonempty description, active unlocked assigned participant, explicit confirmation. Confirmation is not a second-factor or approval workflow. Replaced original broad transition RPC with checked signature in isolated replay only. Added protected API to configure draft edge conditions, with revision and audit.
- Added 10 boolean invariants, 8 expected-rejection scenarios, 2 explicit successful transition assertions, and 8 draft editor assertions. New isolated run 47722338964: SQL step pending/pending at recording. Do not claim passing unless confirmed.
- Next: verify current CI, protected graph CRUD and available-transition list, participant management, UI/Edge binding, E4 typed fields and E7 automations; no need to migrate old business records. No cloud changes, deletion, deployment or merge. Existing owner and Production remain untouched. See ADR-001 for assumptions and remaining release gates.


## E2 full process draft editor — 2026-12-07
- Previous transition-rule run 47722338964: build/typecheck/lint and isolated SQL succeeded. Initial full graph editor run 47722816278: build/typecheck/lint and SQL succeeded, including 17 grouped draft editor assertions.
- Added owner-only new process/draft creation, atomic full graph snapshot replacement, read snapshot, paginated process list with configuration revision, and four fixed gateway routes for list/get/save/publish. Incomplete drafts can be saved but cannot publish; published/request-referenced drafts cannot be replaced. Strict payload limits and schema, stage/edge FKs, typed conditions and role grants; failed writes roll back, snapshots audited. No legacy fallback; missing RPC returns 503; configuration revision encoded as decimal string.
- Latest run 47722960137 covers pagination (six additional checks) and gateway source. SQL step pending/pending at recording. Full latest Vitest and Edge HTTP tests not yet verified.
- Assumptions: save replaces entire selected draft, new version requires fresh stage UUIDs, process rename separate, empty role selection denies access. No legacy data migration. Next: client API/actual visual editor, available transitions list and participant management, process role discovery, isolated full Supabase replay and scoped cutover. No cloud DDL/DML, deletion, Edge deployment, merge or promotion. Production remains unchanged.


## E2 application process editor — 2026-12-07
- Completed prior CI 47722960137: 885/926 Vitest, 41 historical failures, 105/120 files passed; build, typecheck, lint and isolated SQL including paginated editor list passed.
- Added protected role discovery with SQL assertion, typed client API and graph helper tests, stage/edge editor and /processes workspace, owner sidebar entry and read timeout policy. Actual UI uses the explicit new gateway operations. Saves atomic draft snapshots with string revision, checks graph validity before publish, clones with fresh stage IDs and reloads authoritative configuration after publish. No legacy fallback. Conflicts/uncertain mutations block retries until reload. UI is a card/form editor, not drag-and-drop graph canvas.
- Latest implementation commit 9cd7305, CI 47723630222: Set up job:completed/success; Run actions/checkout@v4:completed/success; Run oven-sh/setup-bun@v2:completed/success; Install dependencies:completed/success; Dependency advisory audit (informational):completed/success; Run bun run build:completed/success; typecheck:completed/success; lint:quality:completed/success; E1 permission core SQL (isolated):in_progress/pending; test:pending/pending; Post Run oven-sh/setup-bun@v2:pending/pending; Post Run actions/checkout@v4:pending/pending at recording. Seven additional client unit tests; do not claim their success until confirmed. Vercel non-production deployment of 40c35ad READY (https://crm-qfb80pwfg-kramolla1.vercel.app/processes). Latest deployment state: READY. 
- No cloud migration, Edge deployment, data removal, merge or promotion. New process page may report unavailable server API until deployment; no cloud end-to-end browser verification. Existing role-based navigation is transitional, server owner guard is authoritative. Next priority is full isolated Supabase replay and controlled Preview integration, then available transitions, assignment, creation/list UI and E3. Preserve no legacy-data-compatibility decision and production boundary.
