# Retired Canvas access configuration

The sole source of request and transition permissions is the personal board ACL, intersected with the primary board. The global role editor still manages global operations. Saved view assignment (employee/team/role) is a display preference, not authorization.

The legacy transition role editor and single-audience board editor are no longer mounted by the current routes. Their source helpers remain only as unused historical modules; their Edge operations are retired and their RPCs are inaccessible to application roles. Nonempty role arrays in graph/board saves are rejected. The schema definitions are retained but inserts/updates to the three old ACL tables are blocked; deletes remain possible for existing cleanup and graph/board-save internals. No data migration is needed because the three tables are empty in Preview.

Canonical request comments, attachments, export and deletion are not enabled by these changes. Legacy task attachment handlers still refer to the legacy task model and are restricted by its existing owner gate; they must not be used for canonical request data. Standalone storage authorization and saved-view assignments are not modified.
