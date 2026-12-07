# E3.6 selective Preview release checklist

Status: PREPARATION ONLY. No deployment authorized by this document; gates must be satisfied. Do not use the whole development branch gateway.

## Verified baseline (2026-12-07)

- Supabase Preview project `viyntuqohngjqdtdlnhg`, PostgreSQL 17.12. Canonical board audience installed. `private.crm_wip_rules`, `private.crm_requests.stage_responsible_id`, and `public.local_crm_request_wip_audit(text,uuid,integer,bigint)` absent.
- Live `crm-gateway` v19: ACTIVE source with 11 files; `verify_jwt=false` is intentional custom-session contract. No WIP or onboarding route in v19.
- Candidate source pinned at `e6fb9ae3304884e247c40f14187eb6804336df5e`. Nine existing dependency files byte-identical to live v19; index.ts and rpc-errors.ts need selective updates, wip-routes.ts is a new dependency.

## SQL migration sequence

Review exact committed candidates in order (not a migration history entry yet):
1. workflow-wip.candidate.sql
2. workflow-wip-integration.candidate.sql
3. board-wip-warning.candidate.sql
4. stage-responsibility.candidate.sql
5. wip-audit.candidate.sql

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
Add the exact wip-routes.ts file from pinned source e6fb9ae. It has only local imports http.ts, uuid-validation.ts and rpc-errors.ts. It dispatches twelve explicitly allowlisted WIP operations, never falls back to legacy routing for a recognized malformed operation and retains the SQL session/scope checks. In rpc-errors.ts apply only the added details type and exact P0001/CRM_WIP_LIMIT → HTTP 409 response in safeRpcResponse. Keep the nine other existing dependency files byte-identical. Expected deployed bundle: 12 files, verify_jwt=false unchanged. No crm_employee_create or crm_employee_active_set route. Preserve v19 baseline for rollback.

Deno 2.9.8 isolated adapter check and all three Deno response-contract test groups passed in CI 47872408261 (12 operations; validation and error mapping). No credentials, real network or account authentication used. The complete entry point typecheck is a separate gate; Deno version is the CI test version, not a claim about the deployed Supabase Edge Runtime.

## Release gates

- [ ] Final full CI (no skipped regressions), SQL fixtures and both two-session last-slot races.
- [ ] Verify latest two-session eligibility lock tests; target account/profile/role shared NOWAIT locks added, conflict maps to 409. Broader legacy actor/session and account lifecycle concurrency review still required. No automatic clearing or release.
- [x] Rehearse exact five SQL candidates at e6fb9ae in Preview with rollback. Three WIP tables RLS and no direct CRUD, twelve service-only RPCs, no grants or seed rules, participant eligibility projection and shared NOWAIT guard verified; all additions absent after rollback. Advisor coverage complete: historical asset_versions versions_read auth_rls_initplan and pg_net extension_in_public warnings remain.
- [x] Deno check of WIP adapter and isolated HTTP response contracts (mock RPC only, CI 47872408261).
- [ ] Complete entry point Deno check (new CI step), then authorized Preview smoke checks after separate deploy decision. Invalid session, malformed inputs, unavailable RPC, scope denial, stale revision, exact 409, no hidden bucket counts.
- [ ] Selective Preview SQL migration and gateway deployment only after gates; verify live bundle version/file contents and no onboarding.
- [ ] Browser end-to-end acceptance using approved test accounts/data only. Never bypass blocked authentication tests or use real users as fixtures.
- [ ] Confirm no Production or stable branch change. No automatic release on completion of CI.
