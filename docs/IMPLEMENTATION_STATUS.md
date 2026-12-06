# CRM — Implementation status

Updated 2026-12-07. E0 stabilization in progress; E1 not started.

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

## E0 acceptance and next work
1. E0.1: Git refs verified; offline bundle remains necessary.
2. E0.2: private verified; branch protection unavailable on Free and explicitly accepted. Procedural gate: only work branch edits, no delete/force push to main/preview/backup, PR review and full green checks before merge; preserve offline bundle.
3. E0.3: owner verified URLs; code isolation tests passed previously (5/5); independently verify runtime Network and gateway behavior; reconcile main history after green checks.
4. E0.4: inventory done, local restore/replay and actual encrypted backup outstanding. No cloud history repair, reset, new paid project or credential copying.
5. E0.5: continue reviewing failures by behavior: permission checks, photo approval/archives, upload, workflow transitions, realtime, outdated labels and palette. Do not blanket-update expectations. Legacy brand-specific visual tests require target design decision or documented intentional changes. Browser smoke and negative authorization tests remain; role tests limited by owner decision; use isolated local fixtures for roles without changing Preview.
6. Only mark E0 accepted after verified restore, regression review/green CI, environment smoke and documented exceptions. E1 not started.
