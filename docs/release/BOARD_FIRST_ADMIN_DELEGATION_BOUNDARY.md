# Delegated administration — implementation boundary

Preview. No new delegation grants are enabled by this document.

## Decision
Do not use the legacy role names or broad employees.manage permission to infer administrative hierarchy. The current model has independent global rights and per-Canvas ACLs, so comparison of role names or counts of grants cannot establish whether one user is subordinate to another.

Owner remains the sole authority for role definitions, delegation assignment/revocation, employee account creation/activation, owner binding, password reset and ACL configuration until a separately reviewed scoped mechanism is implemented.

## Minimum safe delegation design
- Separate capability keys by operation, not a single all-admin wildcard.
- Require explicit owner-issued scope (specified employee or organizational unit); resolve persisted target relationships on the server. No automatic self-scope, implicit grant from Canvas membership, or delegation chain.
- No delegated changes to the caller, bound owner, system role, other delegated administrator or a target outside the explicit scope. A target with any administrative capability is excluded from the initial delegated scope; equal/higher privilege is never inferred from role names.
- Initially consider non-security profile edits and limited lock/unlock only. Do not delegate password reset, login/Telegram ID changes, role assignments, ACL modifications, onboarding, activation or delegation grants without separate review. These affect identity or access.
- All administrative mutations require active, unlocked actor; recheck current role and effective capability; lock configuration and target; compare revision and persisted state; audit actor, action, target and field names, never secrets. No stale-grant execution.
- UI shows only server-authorized target/operation pairs. Client filtering is not authorization. Revocation affects the next request.
- New operations must not call retired staff_create, staff_update, manage_role, manage_employee or account_security_activate.

## Current migration
Retired operations are blocked in local_gateway and direct legacy mutation RPCs lose service_role EXECUTE. Existing recovery routes use bound owner checks; unlock routes through canonical security RPC; activation is rejected. Password reset uses active owner verification and non-system target checks; self-service change_password remains unchanged. This is prerequisite hardening, not activation of delegated access. Existing owner account data is not changed. The transition role-grant editor is a separate legacy configuration surface and remains for coordinated cutover review.
