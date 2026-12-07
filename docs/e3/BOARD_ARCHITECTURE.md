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
Real Preview schema DDL and ACL rehearsal succeeded inside rolled-back transaction. Full isolated integration tests cover multi-process grouping, pagination, scoped cards, visibility, stale writes, atomic replacement and board isolation. Initial CI 47731599553 SQL step failed; detailed log unavailable while job still running. No migration or Edge deployment until diagnosed and verified. Gateway candidate includes unaccepted employee onboarding routes from prior increment; do not deploy wholesale without reviewing the pending authentication gate. Use a reviewed release diff or complete authentication acceptance first.

Next: resolve test failure, complete Preview integration, implement owner board editor and employee board viewer. Then implement checked move semantics and WIP concurrency separately. Existing /boards legacy path stays untouched until controlled cutover.
