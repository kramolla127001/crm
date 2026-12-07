# E3.6 selective Preview release checklist

Status: PREPARATION ONLY. No deployment authorized by this document; gates must be satisfied. Do not use the whole development branch gateway.

## Verified baseline (2026-12-07)

- Supabase Preview project `viyntuqohngjqdtdlnhg`, PostgreSQL 17.12. Canonical board audience installed. `private.crm_wip_rules`, `private.crm_requests.stage_responsible_id`, and `public.local_crm_request_wip_audit(text,uuid,integer,bigint)` absent.
- Live `crm-gateway` v19: ACTIVE source with 11 files; `verify_jwt=false` is intentional custom-session contract. No WIP or onboarding route in v19.
- Candidate source pinned at `0bada3db4a4b735633122e21becfa83bed690c86`. Nine other files byte-identical to live v19; index.ts and rpc-errors.ts differ.

## SQL migration sequence

Review exact committed candidates in order (not a migration history entry yet):
1. workflow-wip.candidate.sql
2. workflow-wip-integration.candidate.sql
3. board-wip-warning.candidate.sql
4. stage-responsibility.candidate.sql
5. wip-audit.candidate.sql

Rehearse final exact sequence with rollback, inspect dependencies, RLS and function ACL. Preserve existing ordinary RPC signatures. No default role grants, rules or seed data. Require passing isolated SQL including concurrency, rule deactivation and responsibility lifecycle. Do not activate E5 employee onboarding. Record actual migration version and exact content in repository only when applied to Preview.

## Gateway selective delta

Start from freshly fetched v19 source and reject unexpected baseline changes. In index.ts insert the exact 7318-character segment from pinned source beginning with:
```
    // Request-local audit. Never return private bucket identities or occupancy.
```
up to (excluding):
```
    // E3.5 team and personal board audience; restrictive scope.
```
The latter anchor occurs at the same prefix position in live v19 and work source; preceding prefix is identical. Preserve the remaining live source. Allowed new operations:
- crm_request_wip_audit
- crm_wip_rules
- crm_wip_rule_save
- crm_wip_employee_rule_save
- crm_board_wip_warnings
- crm_board_wip_warning_set
- crm_request_responsible_set
- crm_request_handoff
- crm_board_handoff
- crm_request_create_override
- crm_request_transition_override
- crm_board_move_override

In rpc-errors.ts apply only the added details type and exact P0001/CRM_WIP_LIMIT → HTTP 409 response in safeRpcResponse. No raw detail/capacity leak. Retain all other dependency files and verify_jwt setting. Verify the prepared bundle contains no crm_employee_create or crm_employee_active_set route. Preserve the v19 baseline for rollback.

## Release gates

- [ ] Final full CI (no skipped regressions), SQL fixtures and both two-session last-slot races.
- [ ] Review legacy account lifecycle paths that do not acquire the E1 singleton; verify safety of assignment eligibility during concurrent changes. No automatic clearing or release.
- [ ] Rehearse exact final SQL in Preview with rollback; ACL and no default grants; record security advisors and unresolved issues.
- [ ] Run Deno check / isolated Gateway HTTP checks with no real credentials; then authorized Preview smoke checks after separate deploy decision. Invalid session, malformed inputs, unavailable RPC, scope denial, stale revision, exact 409, no hidden bucket counts.
- [ ] Selective Preview SQL migration and gateway deployment only after gates; verify live bundle version/file contents and no onboarding.
- [ ] Browser end-to-end acceptance using approved test accounts/data only. Never bypass blocked authentication tests or use real users as fixtures.
- [ ] Confirm no Production or stable branch change. No automatic release on completion of CI.
