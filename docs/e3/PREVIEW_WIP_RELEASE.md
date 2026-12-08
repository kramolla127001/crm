# E3.6–E3.7 selective Preview release checklist

Status: PREPARATION ONLY. No deployment authorized by this document; gates must be satisfied. Do not use the whole development branch gateway.

## Verified baseline (2026-12-07)

- Supabase Preview project `viyntuqohngjqdtdlnhg`, PostgreSQL 17.12. Canonical board audience installed. `private.crm_wip_rules`, `private.crm_requests.stage_responsible_id`, and `public.local_crm_request_wip_audit(text,uuid,integer,bigint)` absent.
- Live `crm-gateway` v19: ACTIVE source with 11 files; `verify_jwt=false` is intentional custom-session contract. No WIP or onboarding route in v19.
- Candidate SQL and WIP route module pinned at `e6fb9ae3304884e247c40f14187eb6804336df5e`; full Gateway source type-narrowing at `e4972b52b0c9943e03a85d4a14d64f0bb9d0a3f2`. Nine existing dependency files byte-identical to live v19; index.ts and rpc-errors.ts need selective updates, wip-routes.ts is a new dependency.

## SQL migration sequence

Review exact committed candidates in order (not a migration history entry yet):
1. workflow-wip.candidate.sql
2. workflow-wip-integration.candidate.sql
3. board-wip-warning.candidate.sql
4. stage-responsibility.candidate.sql
5. wip-audit.candidate.sql
6. multi-responsibility.candidate.sql
7. transition-completion.candidate.sql

Rehearse final exact sequence with rollback, inspect dependencies, RLS and function ACL. Preserve existing ordinary RPC signatures. No default role grants, rules or seed data. Require passing isolated SQL including concurrency, rule deactivation and responsibility lifecycle. Do not activate E5 employee onboarding. Record actual migration version and exact content in repository only when applied to Preview.

## Gateway selective delta (updated after Deno extraction)

Start from freshly fetched v19 source and reject unexpected baseline changes. In index.ts add only the import immediately after http.ts:
```ts
import { handleWipRoute } from "./wip-routes.ts";
```
Insert the following dispatch just before the existing E3.5 team/personal board audience comment, after the existing custom session format check:
```ts
    // E3.6 explicit WIP routes, with SQL as the authorization authority.
    const wipResponse=await handleWipRoute(op,data,token,(name,params)=>admin.rpc(name,params));
    if(wipResponse)return wipResponse;
```
Add the exact wip-routes.ts file from pinned source e6fb9ae. It has only local imports http.ts, uuid-validation.ts and rpc-errors.ts. It dispatches twelve explicitly allowlisted WIP operations, never falls back to legacy routing for a recognized malformed operation and retains the SQL session/scope checks. In rpc-errors.ts apply only the added details type and exact P0001/CRM_WIP_LIMIT → HTTP 409 response in safeRpcResponse. For product_suggest, apply the runtime-equivalent query type narrowing from e4972b5 if the existing v19 block matches: bind data.query to const query:unknown, validate typeof query and preserve the exact length and control-character checks; pass the validated query to the same RPC. Keep the nine other existing dependency files byte-identical. Expected deployed bundle: 12 files, verify_jwt=false unchanged. No crm_employee_create or crm_employee_active_set route. Preserve v19 baseline for rollback.

Deno 2.9.8 isolated adapter check and all three Deno response-contract test groups passed in CI 47872408261 (12 operations; validation and error mapping). No credentials, real network or account authentication used. The complete entry point typecheck is a separate gate; Deno version is the CI test version, not a claim about the deployed Supabase Edge Runtime.

## Release gates

- [x] Full CI at a124b43 (47873273953): all checks passed, including 1000 Vitest and Deno.
- [x] Canonical actor guard CI 47953019194 and full multiple responsibility CI 47955145658 (1003/1003).
- [x] Target account/profile contention regression: CI 47872038323 complete, SQL races and all 1000 Vitest passed; target shared NOWAIT locks conflict safely with both legacy write orders.
- [x] Canonical actor/session concurrency gate and multi-responsible last-slot race passed in 47955145658.
- [x] Rehearse exact five SQL candidates at e6fb9ae in Preview with rollback. Three WIP tables RLS and no direct CRUD, twelve service-only RPCs, no grants or seed rules, participant eligibility projection and shared NOWAIT guard verified; all additions absent after rollback. Advisor coverage complete: historical asset_versions versions_read auth_rls_initplan and pg_net extension_in_public warnings remain.
- [x] Deno check of WIP adapter and isolated HTTP response contracts (mock RPC only, CI 47872408261).
- [x] Full Gateway entry point Deno check passed in 47873109452 and 47873273953. The product_suggest type-only repair is included in the selective delta.
- [ ] Authorized Preview smoke checks after separate deploy decision. Invalid session, malformed inputs, unavailable RPC, scope denial, stale revision, exact 409, no hidden bucket counts.
- [ ] Selective Preview SQL migration and gateway deployment only after gates; verify live bundle version/file contents and no onboarding.
- [ ] Browser end-to-end acceptance using approved test accounts/data only. Never bypass blocked authentication tests or use real users as fixtures.
- [ ] Confirm no Production or stable branch change. No automatic release on completion of CI.

Latest SQL rehearsal (cbd173e, 2026-12-08): all five candidates with canonical actor guard applied in a transaction and rolled back. Verified eight expected mutation/administration function definitions reference the new guard, twelve RPCs service-only, no default grants or rule seeds, helper inaccessible to application roles; post-rollback all additions absent. No live session creation or auth attempt. This does not substitute for the pending two-session SQL tests. User clarified legacy mechanisms need not be retained; compatibility is a rollout boundary only, not a target requirement.

## Current target supersedes older candidate pins (2026-12-08)
- Do not deploy the former scalar responsibility candidate in isolation. Seven exact candidate files as of 94147937ac35a313c82b2cc8aa9804168c9a1253 rehearsed in Preview and rolled back. No live grants, rules, approvals or activation; all newly added structures absent after rollback. New permission requests.approve_transition explicit only. Changelog markdown inaccessible; PostgreSQL contracts verified by rollback.
- Gateway selective module now at ad645aa; 15 allowlisted operations (singular assignment/handoff replaced, five plural/creation routes and approval_set added). rpc-errors.ts must include the exact P0001/CRM_COMPLETION_REQUIRED safe 409 mapping as well as CRM_WIP_LIMIT. Existing plain transition/board routes use safeRpcResponse. Keep same live v19 baseline/import/dispatch and 12-file bundle, no unrelated onboarding. Older pin above is historical only.
- [ ] Final full CI after completion configuration, permission, board and concurrent approval tests. Build/typecheck/lint and Deno green at ad645aa; no final full SQL/UI acceptance yet. Validate latest source pin before any migration.

## E4 boundary
E3.7 full CI 47956778289 at 80ecd4f succeeded, including board quorum and concurrent votes. E4 typed-field source is under development; do not include E4 SQL, permission, or its two Gateway routes in an E3-only release. Pin E3 source at 80ecd4f for selective release. E4 separate candidate docs/e4/typed-fields.candidate.sql and its own gate; populated SQL test failed, not deployable. See docs/e4/FIELDS_DESIGN.md. No persistent changes.
