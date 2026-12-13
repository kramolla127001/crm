-- Preview only. Additive staging model: NO existing authorization predicate reads these tables.
-- Activate only after every request/module entry point is migrated coherently.
-- Rows are private; no public RPC or direct client access is introduced in this migration.
CREATE TABLE private.crm_global_permission_overrides (
 user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
 permission_key text NOT NULL REFERENCES public.app_permissions(key),
 allowed boolean NOT NULL,
 PRIMARY KEY (user_id,permission_key),
 CHECK (permission_key IN ('catalog.view','catalog.create','catalog.edit','catalog.delete',
 'storage.view','storage.manage','analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards',
 'staff.view','employees.manage','security.unlock_accounts','profile.edit_self','profile.change_password'))
);
-- NULL employee identifies a named board-local template. A member can inherit exactly one template
-- from the same board. Missing rows inherit; an explicit false overrides inherited grants.
CREATE TABLE private.crm_board_acl_profiles (
 board_id uuid NOT NULL REFERENCES private.crm_boards(id) ON DELETE CASCADE,
 id uuid NOT NULL DEFAULT gen_random_uuid(),
 kind text NOT NULL CHECK (kind IN ('template','member')),
 name text,
 employee_id uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
 template_id uuid,
 template_kind text GENERATED ALWAYS AS ('template'::text) STORED,
 active boolean NOT NULL DEFAULT true,
 PRIMARY KEY (board_id,id),
 UNIQUE (board_id,id,kind),
 UNIQUE (board_id,employee_id),
 UNIQUE (board_id,name),
 FOREIGN KEY (board_id,template_id,template_kind) REFERENCES private.crm_board_acl_profiles(board_id,id,kind) ON DELETE NO ACTION,
 CHECK ((kind='template' AND employee_id IS NULL AND template_id IS NULL AND name IS NOT NULL AND char_length(btrim(name)) BETWEEN 2 AND 80)
 OR (kind='member' AND employee_id IS NOT NULL AND name IS NULL))
);
-- Board-wide scopes preserve the distinctions in the previous policy for a non-expanding migration.
-- A board is not itself a grant to read every request.
CREATE TABLE private.crm_board_acl_operations (
 board_id uuid NOT NULL,
 profile_id uuid NOT NULL,
 operation text NOT NULL CHECK (operation IN ('board.view','tasks.create','tasks.view_details','tasks.edit_description','tasks.assign','requests.edit_fields','requests.transition','requests.approve_transition','history.view','requests.wip_audit_view','requests.wip_override')),
 scope text NOT NULL CHECK (scope IN ('all','created','assigned','team','department')),
 allowed boolean NOT NULL,
 PRIMARY KEY (board_id,profile_id,operation,scope),
 FOREIGN KEY (board_id,profile_id) REFERENCES private.crm_board_acl_profiles(board_id,id) ON DELETE CASCADE,
 CHECK (operation<>'board.view' OR scope='all'),
 CHECK (operation<>'tasks.create' OR scope<>'assigned')
);
-- A stage is version-specific. Do not reference the mutable board_stage_map directly:
-- existing board configuration rewrites mappings. At write/read activation enforce board mapping,
-- primary-board identity and version/process consistency, failing closed on stale mappings.
CREATE TABLE private.crm_board_acl_stage_operations (
 board_id uuid NOT NULL,
 profile_id uuid NOT NULL,
 version_id uuid NOT NULL,
 stage_id uuid NOT NULL,
 operation text NOT NULL CHECK (operation IN ('tasks.view_details','tasks.edit_description','tasks.assign','requests.edit_fields','requests.transition','requests.approve_transition','history.view','requests.wip_audit_view','requests.wip_override')),
 scope text NOT NULL CHECK (scope IN ('all','created','assigned','team','department')),
 allowed boolean NOT NULL,
 PRIMARY KEY (board_id,profile_id,version_id,stage_id,operation,scope),
 FOREIGN KEY (board_id,profile_id) REFERENCES private.crm_board_acl_profiles(board_id,id) ON DELETE CASCADE,
 FOREIGN KEY (stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id)
);
CREATE TABLE private.crm_board_acl_fields (
 board_id uuid NOT NULL,
 profile_id uuid NOT NULL,
 version_id uuid NOT NULL,
 stage_id uuid NOT NULL,
 field_key text NOT NULL,
 access text NOT NULL CHECK (access IN ('hidden','read','edit')),
 PRIMARY KEY (board_id,profile_id,version_id,stage_id,field_key),
 FOREIGN KEY (board_id,profile_id) REFERENCES private.crm_board_acl_profiles(board_id,id) ON DELETE CASCADE,
 FOREIGN KEY (stage_id,version_id) REFERENCES private.crm_process_stages(id,version_id),
 FOREIGN KEY (version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key)
);
CREATE TABLE private.crm_board_acl_transitions (
 board_id uuid NOT NULL,
 profile_id uuid NOT NULL,
 version_id uuid NOT NULL,
 from_stage_id uuid NOT NULL,
 to_stage_id uuid NOT NULL,
 allowed boolean NOT NULL,
 PRIMARY KEY (board_id,profile_id,version_id,from_stage_id,to_stage_id),
 FOREIGN KEY (board_id,profile_id) REFERENCES private.crm_board_acl_profiles(board_id,id) ON DELETE CASCADE,
 FOREIGN KEY (version_id,from_stage_id,to_stage_id) REFERENCES private.crm_process_transitions(version_id,from_stage_id,to_stage_id)
);
ALTER TABLE private.crm_global_permission_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_acl_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_acl_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_acl_stage_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_acl_fields ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_board_acl_transitions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_global_permission_overrides,private.crm_board_acl_profiles,
 private.crm_board_acl_operations,private.crm_board_acl_stage_operations,
 private.crm_board_acl_fields,private.crm_board_acl_transitions FROM PUBLIC,anon,authenticated,service_role;
-- Future owner-bound mutations must use e1_admin_guard and e1_admin_record in one transaction.
-- Do not populate or activate policies until the authoritative evaluator is installed.
