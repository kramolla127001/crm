# E3 — canonical configurable boards, first slice

A board is a projection of canonical requests. It has no request table, no independent request lifecycle, and no copy of a request's stage.

## Data model
- crm_boards: identity, name, active flag.
- crm_board_columns: ordered presentation groups (1–24 columns).
- crm_board_stage_map: stage UUID to one column within a board; the same stage may appear on other boards. Up to 512 stage mappings per board.
- crm_board_role_grants: explicit access to the board metadata. Does not grant view, transition, assignment, or other request capabilities.
- Only published version stages can be mapped; version identifiers remain implicit in immutable stage UUIDs. New process versions do not automatically inherit mappings. Owner must map new stage UUIDs explicitly. Unmapped requests remain accessible through the canonical request workspace, not through this board.

## API and security
- local_crm_board_save: owner-only, shared configuration revision, atomic snapshot replacement, audit. Invalid stage/role/column causes rollback; no physical board deletion. Inactive boards visible only to protected owner.
- local_crm_board_list: visible metadata; owner obtains configuration revision even for empty catalog.
- local_crm_board_get: owner obtains mappings and roles, employee obtains names/IDs of columns only.
- local_crm_board_cards: explicit board and column access followed by existing scoped tasks.view_details authorization for every request; keyset paging. No unfiltered counts or implicit owner request permission.
- All new tables are private, RLS on, direct client/service role ACL removed. RPC execution granted only to service_role; current session required. No seed data or grants.
- First slice keeps manual ordering of columns, not manual ranking of requests. Cards sort by request number descending. No filtering, WIP enforcement, drag/drop, configurable fields, swimlanes or aggregation yet. These must not be simulated by moving cards client-side without updating the request via its authoritative transition RPC.

## Validation / rollout
Real Preview rollback-only DDL and ACL rehearsal succeeded. Initial isolated SQL CI failed because docs/e3 was not copied into the container; c28c377 fixes this. Runs 47732295228 and 47732476387 passed build/typecheck/lint and isolated SQL (including board integration spec). Full Vitest pending at recording.

Exact candidate applied to crm-preview as 20261207015942_crm_canonical_boards; RLS and table/RPC ACL verified. Zero boards and grants seeded. crm-gateway v15 ACTIVE: only E3 dispatch block added to deployed v14; unaccepted employee onboarding excluded, all dependencies unchanged. Branch gateway still contains onboarding and must not be deployed wholesale. No HTTP/browser acceptance yet.

Read-only /canonical-boards workspace (3b9ce10) is separate from legacy /boards; it paginates board metadata and each column, refreshes explicitly and never changes request lifecycle. Source build/typecheck/lint passed. No Vercel actions or frontend deployment verification.

Next: owner editor for ordered columns, published stages, explicit role grants and optimistic revision, then negative HTTP/browser acceptance, checked move semantics and WIP concurrency separately. Existing /boards legacy path stays untouched until controlled cutover.

## Owner editor
The editor is implemented in src/components/boards/canonical-board-editor.tsx and is opened only when the server list supplies the owner configuration revision. Existing board edits also require the owner configuration projection. The existing server configuration API remains authoritative. Select published versions through the paginated process catalog; each selected stage maps to at most one column per board. Moving an already mapped stage is explicit and confirmed. Column reorder changes presentation only. Role selection does not grant request access. Failed/uncertain saves require closing and reloading the list before another write; the client never retries mutations automatically. Existing mapped stage IDs may be displayed until their version is opened. Tests for pure editor operations and mocked UI flows have been added; current CI 47733462214: Run bun run build: success; typecheck: success; lint:quality: success; E1 permission core SQL (isolated): success; test: in_progress. No browser acceptance or frontend rollout verified. Next: verify tests, improve mapped-stage labels, and implement server-checked card movement.

## Board-constrained movement (E3.4)
Preview migration 20261207021422_crm_canonical_board_moves adds two service-only RPCs. The options RPC returns only authorized request transitions that map to the chosen board; aggregate columns can expose more than one explicit stage choice. Move requires an active visible board, current source and target mapping in the request's immutable published version, scoped view/transition and expected request revision; serializes against E1 configuration and calls the existing checked transition RPC. No duplicate workflow or events. Mouse DnD opens an explicit stage selector; a move button also supports keyboard/touch and same-column stage changes. No optimistic card mutation; success refreshes server data and errors require refresh before retry. Gateway v16 deployed selectively in Preview; onboarding excluded. SQL integration passed; six additional client tests added; current CI 47734157657: Run bun run build: success; typecheck: success; lint:quality: success; E1 permission core SQL (isolated): success; test: in_progress. Actual browser/HTTP and parallel-client acceptance not verified. WIP, saved views, filters, configurable card fields and manual ranking are not implemented here.

## Search and card presentation (E3.3)
Preview migration 20261207022051_crm_canonical_board_search_display adds private per-board card_fields and three service-only RPCs. Search is literal case-insensitive title substring or exact decimal request number; optional terminal filter combines with search before keyset pagination. Every row still requires scoped tasks.view_details and visible board/column. No hidden counts or new fields. Owner display changes require current configuration revision and are audited; four optional fields are allowlisted, title always displayed, equivalent save is no-op. Existing board save preserves display settings. These are shared presentation settings, not field-level authorization or saved personal views. UI explicit Apply/Reset resets column cursors; independent owner panel blocks repeat save after uncertain result. Gateway v17 deployed selectively. Build/typecheck/lint/SQL passed; six additional client tests added, run 47734950391: Run bun run build: success; typecheck: success; lint:quality: success; E1 permission core SQL (isolated): success; test: in_progress. Browser/HTTP and realistic data performance remain unverified.

## E3.5 — Personal saved views

`private.crm_board_views` stores presentation preferences, not request copies. Ownership is the actor derived from the verified application session; clients cannot choose an owner. Every list/save/archive call rechecks board access. Users (including system owner acting as an ordinary view owner) cannot see or mutate another user's personal views. RLS is enabled and no client/direct table grants are present; service_role may execute only the public RPCs.

A view records a name, search, terminal filter, optional allowed card-field override, active flag, revision and updated timestamp. NULL override inherits the board configuration dynamically; an empty array shows the mandatory title only. Active names are unique case-insensitively per board and user; 20 active views maximum. The write path serializes quota checks under the board row lock and takes the shared administrative lock to preserve access-revocation semantics. Updates and archives use expected revision; an unchanged save preserves revision. Archive is logical, not physical deletion. The client reloads after writes and blocks repeat writes when the outcome is uncertain.

Preview migration 20261207022606_crm_canonical_board_personal_views and gateway v18 applied after isolated SQL and rollback-only DDL/ACL checks. No request or role changes. Personal views are not shared/team boards or shared templates; automatic default selection and archive restoration are not in this slice. UI is committed to work/e0-stabilization, not verified in deployed browser.


## E3.5 — Board audience and shared templates

Board audience narrows existing role-granted access to an active team within an active department (active membership required) or a specific employee. No audience means the existing role-only behavior; membership alone grants nothing. Protected owner retains configuration access, not implicit access to requests. The shared visibility predicate is reused by board listing, cards, moves and saved views. Audience edits use the owner configuration revision and audit.

Shared templates are separate from personal views, scoped to a board, editable only by the protected owner, and readable only while the board is visible. Maximum 20 active templates; names unique case-insensitively per board; optimistic per-template revision, soft archive, allowlisted fields, no automatic promotion of private views. Configuration mutations are serialized and audited.

Preview migration 20261207111909_crm_canonical_board_audience_shared_views applied after isolated SQL and rollback-only DDL/ACL rehearsal; gateway v19 selectively deployed, onboarding excluded. Run 47736582898: build/typecheck/lint/SQL passed, 3 team UI tests passed, 940/981 total Vitest (41 existing failures). Zero new business data/grants. Browser/HTTP acceptance outstanding. Next: WIP transactional semantics, including non-board transitions and overlapping mappings.
