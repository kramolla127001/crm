# Test relevance review — 2026-12-08

## Scope and evidence
The owner does not require the former application mechanisms to be preserved. The canonical model is private.crm_requests, versioned processes, explicit permissions and scopes, canonical boards, WIP, multiple responsible users, field ACL, forms and typed transition conditions. Legacy routes (/tasks, /boards, /employees, /products, /storage, /analytics) still exist and are accessible under their respective existing policies. Do not equate "legacy" with safe to delete while a route or RPC remains exposed.

At the review checkpoint before the new audit test there were 145 frontend test files. After adding admin-audit: 146 frontend, 36 SQL specs, 1 Deno suite and 1 Node suite (184 files total; this is file count, not test case count). TEST_INVENTORY.json explicitly classifies every file. Initial classification by feature/name followed by sampled source review (permissions, files/storage, assignment, role grouping, dates, status and routing); this is not a claim that every individual assertion was manually reviewed. Verified actual repository tree against the inventory: no missing/stale entries. All 36 SQL suites reachable from the existing psql roots/includes. CI now enforces inventory and SQL wiring.

| Frontend group | Files | Purpose |
|---|---:|---|
| canonical | 27 | Target business model and configuration |
| shared-or-mixed | 30 | Account/session, security, uploads, environment, routing and shared/transitional UI |
| legacy-transition | 89 | Old role/status/file/task contracts, still live pending replacement |

Commands: `bun run test:canonical` (57 target/shared files), `bun run test:legacy` (89 transitional files), `bun run test` (all files), `bun run test:inventory` (inventory/SQL wiring only). The first two are developer convenience profiles; they do not replace full CI. SQL and Deno remain separate required CI gates. No old test deleted, skipped or marked optional.

## Relevance and replacement decisions

| Historical contract | Target replacement / current policy |
|---|---|
| Fixed nine statuses; styling/AI/design-specific stages; queue claim permissions | Versioned stage/transition graph, assignment/WIP/quorum specs. Retain legacy tests until old task workflow is removed. Do not copy fixed statuses into canonical model. |
| Column alone authorizes all old tasks, superuser bypass in old read projection | Canonical scoped permission, explicit role grant and board audience checks. Legacy test task-read-access still protects /tasks and must never be cited as canonical authorization. |
| Hardcoded manager/creator/stylist/designer IDs and photo review | Generic participants, stage responsibles and completion rules. Migrate material/file security invariants to canonical file model before removing old suites. |
| Prior archive/cache/delete behavior | Retain while old archive routes and data model exist; future canonical history/archive should receive its own tests. |
| Exact historical permission catalog count | Replaced fixed count 88 with required capability assertions, uniqueness, valid keys and fail-closed checks. Add final-state SQL registry test against actual implemented operations after all later functions are replaced. Earlier intermediate SQL fixtures retain exact stage-specific expectations. |
| Login, lockout, session headers, safe errors, upload byte validation, resource limits | Still relevant. Retain and expand, not skip. Mixed legacy assumptions may be reviewed individually when replaced. |
| Old navigation only | Added route coverage for settings, requests, roles, organization, audit, processes. |
| Staged SQL assertions | Keep chronological checks for each candidate; add final-state SQL after E4/E5 because later candidate functions replace earlier versions. |
| Release source checks | Retain exact pinned E3/E4 snapshots separate from E5 code. Backup is not required per owner waiver. |

Retire a legacy suite only together with an intentional removal of its active route/API or an equivalent replacement assertion. Never erase a failing security/authorization regression to get green CI. Required shared invariants: scoped access, cross-team isolation, no unauthorized grant, server-side session and role state, request revision and atomic audit, no secret exposure, stable cursor, idempotency, concurrency. Browser smoke and end-to-end live release verification remain separate from isolated unit/SQL tests.

## Verification checkpoint
- Run 47969399726 full successful: 1029/1029 Vitest tests (143 files), E1–E4 isolated SQL, exact selective Gateway and both frontend snapshots. This is the last verified complete baseline before E5.1 and E5 audit work. It does NOT prove new E5 tests.
- Later runs 47970125552, 47970190107, 47971057568 failed before step metadata was reported; job log endpoint returned 404 BlobNotFound when checked. Root cause unverified. No paid resource or quota purchase attempted. Do not mark new E5 tests passed or blame a specific CI billing issue without evidence.
- Actual Preview transaction replay of exact 14 E3/E4 candidates plus E5 audit candidate passed: 10 implemented role operations, 62 public canonical RPCs, private tables RLS and no direct app CRUD, no anon/authenticated canonical RPC or service_role private helper access, no grants or requests. Rollback confirmed audit/E3/E4 absent, no persistent changes. This proves SQL DDL/ACL compatibility, not synthetic owner pagination or browser runtime. Full new E5 SQL and Vitest remain unverified until runners are available.
