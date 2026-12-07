# ADR-001 — Permission-first CRM and revised rollout
Date: 2026-12-07. Status: accepted direction; implementation in progress. Supersedes the order and legacy-regression acceptance criteria in the original master plan, not its safety constraints.

## Decision
Remove hard-coded **business role identities**, not RBAC. A role is a configurable set of permissions. Its name, slug, display labels and board layout must not determine authority. A worker assignment (responsible employee, reviewer, assignee, team) is a task relationship, not an access-control role. Keep existing content-production workflows working through compatibility adapters until their configurable equivalents pass acceptance. Do not delete roles, tables, history, tests or branches simply because they are legacy.

The protected owner/bootstrap recovery path and no-access onboarding state must be explicitly specified separately from business roles. Preserve the existing superuser recovery path until a safe replacement has been verified; never make role management or owner recovery an ordinary self-grantable permission. One owner is the current operating assumption. Multiple roles per employee, delegated grant authority and multi-tenant organizations are not in the first increment.

## Verified baseline
- Existing RBAC tables: public.app_roles, public.app_permissions, public.app_role_permissions, public.profiles.role (one role per profile), profiles.active, app_roles.active.
- private.has_permission joins profile and role, checks both activation flags, then special-cases superuser. private.local_actor checks role/profile activation, session expiry/revocation and account lock. Current CRM sessions are independent of Supabase Auth; keep the server as the authority.
- Cloud Preview has 0 permission rows, 0 role-permission mappings, 0 active non-owner roles by owner decision. Do not restore production mappings or activate legacy roles.
- Transitional registry in src/lib/permission-catalog.ts: 79 existing production permission definitions (metadata only) plus 4 catalog definitions in migration 20261205100000_catalog_permissions.sql. It is not a grant. New permission keys will be defined with their operations; no wildcard matching.
- Read-only audit on Preview: invalid test token rejected by local_actor; missing actor cannot delete; 0 public SECURITY DEFINER functions executable by anon/authenticated. This is not a complete HTTP or private-schema security audit.
- Role-dependent hotspots: permissions.ts (superuser, pending, stylist assignment/rejection, technical unlock), task-detail-selects.ts (fallback candidate role and self-claim role), workflow-columns.ts (role-dependent boards/labels); SQL local_account_security and manage_role restrict unlock by technical_specialist; local_board_action and employee/role administration use superuser checks; local_gateway and task_transition require detailed review. A literal like stylist can also be a *status*, stage or assignment slot: never globally search-replace role strings.

## Target authorization contract
1. Authenticate session, resolve active account/role and effective grants server-side. No grants from request payload, browser state, role label or editable metadata.
2. Check registered operation permission. Deny missing/unknown keys and disabled accounts/roles. UI uses server-validated grants as a hint only.
3. Independently validate resource scope (own/assigned/team/process/all as explicitly granted), data visibility, field-level rules, workflow version and current transition, optimistic version and resource state. Default deny. No implied global scope from a generic grant.
4. Execute in one transaction where possible; record audit actor, action, resource and result. Revocation applies to subsequent commands without relying on stale UI. Never log passwords/session tokens.
5. Keep private schemas and service-only RPCs; RLS enabled, explicit grants/default privileges, no direct browser service role. No arbitrary SQL from UI. Re-test negative authorization and privilege escalation cases.

Permission catalog (supported operation identifiers + metadata) and role grants (administrator's choices) are separate. New scoped capabilities will have a server-backed registry; do not make user-invented string keys executable. The interim explicit-grant helper is intentionally not wired into the old app and is not server authorization. Administrative capabilities must be materialized explicitly or handled by a narrowly controlled recovery mechanism before migrating the old superuser bypass. Unknown and empty grants deny by default.

## Revised roadmap
E0: technical/security/integrity stabilization; backup accepted by owner's attestation; retain CI and existing regression assertions. Record each failure disposition rather than repairing obsolete business-role/palette/UI contracts just to increase pass rate. Critical regressions and unverified authorization remain release blockers.
E1.1: permission catalog; audit frontend/Edge/SQL; define resource scopes and assignment capabilities; additive server model and controlled adapter; verify negative tests and migration. No cloud grants until an isolated replay, review, and explicit rollout decision. E1.1 design and isolated code may proceed in parallel with remaining critical E0 gates; no merge yet.
E1.2: canonical public.tasks, compatible process/version/stage reference and migrate pilot board requests with identity/history preserved. Do not make private.board_requests a permanent silo.
E2: versioned configurable workflow, transitions and authorization conditions.
E3: board views and columns independent of roles.
E4: typed fields/forms and scoped visibility.
E5: role/permission/scope administration UI, grant audit, delegation safeguards and legacy adapter retirement after parity.
E6: analytics with same data scopes. E7: event-driven automation with authorization and deduplication. E8: end-to-end testing/release; production only after explicit approval.

## CI baseline and triage (run 47717281538, 879/920 passed)
41 failures in 15 files. Initial disposition, not a finding that the failures are harmless:
| Group | Failures | Disposition |
|---|---:|---|
| kanban-no-auto-status (8), status-kanban-parity (1) | 9 | E1.1/E2/E3 replace fixed-stage contracts; review override/category/assignment/confirmation safety before deferral; preserve server parity |
| material-gallery (1), task-active-gallery-auto-open (2) | 3 | E2/E4 configurable stage visibility; unauthorized material exposure is a blocker |
| phase-archive-history (1), phase-archive-readonly (2), task-photo-card (6), task-realtime-status (1) | 10 | E0 safety review: immutable archives, approved/purged assets, history, unintended upload, stale data; defer only presentation assertions with verified behavior |
| admin-categories-table (2), task-card-menu (1) | 3 | E0 verify archive vs delete semantics and truthful destructive-action warnings; distinguish text-only differences |
| password-generator (2) | 2 | E0 check generation/reveal/copy safety; wording-only discrepancy separately |
| task-detail-selects (1), task-details-panel (9) | 10 | E3/E4 fixed status headings and layout after verifying actual authorization/transition behavior |
| ld-latte-palette (3), workflow-columns (1) | 4 | design contract; palette decision deferred, malformed regex/semantic token validation to review |
| Total | 41 | Do not skip/disable tests or lower coverage thresholds. |

## Acceptance and release gates
- Same effective grants and resource context produce same decision for two differently named roles.
- Missing grant, unknown grant, absent/expired/revoked/locked session, inactive account/role, wrong scope, hidden field, illegal transition and stale revision deny with no side effect.
- A permission cannot elevate the actor's own administrative authority. Owner recovery is preserved, protected from deletion, tested independently.
- Board and detail views cannot grant actions; server parity, RLS/grants, storage and history remain enforced.
- Critical CI, build, typecheck, lint, authorization regression tests pass. Each legacy test replacement has an explicit mapping to a new invariant; no blanket exclusions. Remaining unreviewed safety failures block merge.
- No production writes, cloud role activation, automatic deletion, migration-history repair, paid environment, merge or deployment promotion in this ADR. Work branch and draft PR remain the staging boundary. Preview fixtures remain unchanged.


## Owner decision: extended resource scopes — 2026-12-07
Owner selected the extended model. Each permission is independently scoped: created, assigned, team, department, selected processes, all. Multiple selected scopes for one permission are alternatives (OR), not implicit permission inheritance. Default deny. Separate department membership is required: belonging to a team does not automatically grant the department scope. Tasks have explicit organizational context; team and department references must agree. Users may belong to multiple teams/departments. The process scope requires explicit selected stable process IDs for that role+permission; an empty selection grants nothing. No task context means the three contextual scopes deny. No implication of edit, delete, transition, field or file rights from a read grant.

Proposed implementation details (not separately specified by owner): one current department/team/process context per task; active membership and active organizational unit checks; inactive processes deny process-scoped operations; process access is independent of department access under OR semantics. Existing created/assigned/all semantics preserved. Changes to assignment/context, membership, scope and process configuration must be separately authorized and audited; users may not expand their own access by moving a task. E1.2/E2 must adopt or migrate provisional process identities into the canonical versioned process model. No workflow/board equivalence inferred. Future cross-scope intersections, multi-organization isolation and hierarchy inheritance are out of scope unless explicitly designed.

Implementation: docs/e1/permission-scopes-extended.candidate.sql (6311cb9), extended spec (b109a6c), wired to disposable SQL CI (77163eb). Adds 26 boolean cases and a FK rejection case; existing 37 base checks retained. No cloud migration, seed grants, legacy role activation, or changes to the current authentication path. Full Supabase replay and application integration remain release gates.


## E1.1 protected administration candidate — 2026-12-07
- A dedicated private singleton binds administration to an explicitly provisioned owner profile UUID, not a mutable business-role name or a grant. No binding is seeded automatically. Provisioning/recovery is an out-of-band database-owner action; the existing active superuser check remains a transitional additional constraint. This is a proposed implementation choice consistent with the single-owner model, not an already deployed replacement of owner recovery.
- Internal candidate functions require the bound owner's valid session, the current configuration revision and target validation. Configuration mutations serialize on the singleton row; successful writes increment the revision and append previous/current values and actor to a private audit log. Rejected changes must be atomic, without mutation or audit revision increment. No tokens/passwords in audit. Owner binding, audit, internal guard and helper functions are not exposed to browser or service_role.
- First vertical slice: five existing task-level keys (tasks.view_details, tasks.edit_article, tasks.edit_description, tasks.edit_priority, tasks.edit_product_url), with six scope options. No empty process scope, unknown process or unsupported operation. Empty scopes explicitly revoke the grant; process selections cascade on revocation. Protected owner/onboarding roles and legacy system roles cannot be modified by this candidate. Membership operations change active state for one explicit team/department relation; no automatic role/account activation. Other catalog operations and contextual capabilities must be classified before expanding this slice.
- Candidate deliberately still writes legacy app_role_permissions for isolated proof. It must NOT be enabled on cloud because legacy code may interpret that same grant without checking scopes. Replace/adapt old entrypoints and prove server parity, session/revocation races, owner recovery, and authorization of task-context mutations first. Scope evaluation alone never authorizes field writes, transitions or access to media.
- Files: docs/e1/permission-admin.candidate.sql (ef55bd2), docs/e1/permission-admin.spec.sql (fd6eed2); CI entry f78dee7. 21 boolean assertions and 14 expected-rejection scenarios. No actual RPC deployment, owner binding, cloud role assignment, migration or grant activation. Concurrency with legacy admin endpoints must be resolved at integration; no claim that all legacy privilege escalation paths have been eliminated.


## E1.1 isolated grants and initial gateway slice — 2026-12-07
- Supersedes the previous candidate's shared-grant-table design. E1 assignments now live in private.e1_role_permissions, with RLS and no direct anon/authenticated/service_role privileges. E1 scope rows reference these assignments. Legacy public.app_role_permissions is not written by new candidate admin functions, and legacy grants cannot grant E1 access. The catalog public.app_permissions remains shared metadata; role/profile activation remains shared identity state. Do not equate grant-table isolation with complete retirement of legacy access paths.
- Candidate changes and fixtures: 5d56646, 7a5059e, ce3b777, 2029ea1, cf53c20. No seed grants or cloud writes. New E1 roles are still subject to the existing session and role activation checks. Existing legacy operations are not yet migrated.
- First read-only operation: public.local_e1_task_summary(text,uuid), candidate 9b5c438. Service-only SECURITY DEFINER RPC with empty search_path, explicit custom session check, fixed tasks.view_details permission, persisted task scope, and explicit projection id/number (decimal string)/status. Missing and unauthorized task have identical 42501 response; invalid session 28000. No arbitrary permission selection, task context or actor from client. No data mutation.
- Gateway route e_task_summary (e010180): validates task UUID, sends only token/task to fixed RPC, maps missing function to 503 E1_NOT_AVAILABLE, never falls back to local_gateway. Source change only, no Edge deploy, no UI integration. The RPC candidate must not be used until isolated tests, full Supabase replay, private grants and owner administration are verified.
- Integration spec 838dff4 and CI include 42746f9: ten boolean grant/ACL checks plus actual service_role/anon/authenticated invocation, minimal projection, unauthorized/missing/revoked-session cases, revocation and legacy grant preservation. Tests use synthetic data and a copy of the exact legacy permission helper from Preview. Latest CI 47720182986 started; results pending at recording. Previous completed run 47719698659: 885/926 Vitest, 41 historical failures, SQL passed. 
- Next: verify current SQL and frontend/Edge checks, add route-level negative tests, ensure all old read/write paths for E1 users cannot bypass scopes, implement protected context lifecycle and scoped mutation adapters. No production deployment or merge. This is a staged compatibility architecture, not a fully integrated CRM authorization replacement.
