-- One-time destructive reset of synthetic Preview business data, authorized 2026-12-13.
-- Preserve the sole active system owner, credentials, sessions, all 16 owner grants,
-- permission catalog, reserved pending role, module settings and security/admin audit.
-- No CASCADE: unexpected foreign-key dependencies must abort the entire migration.
DO $guard$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM private.e1_admin_state a JOIN public.profiles p ON p.id=a.owner_id JOIN public.app_roles r ON r.slug=p.role AND r.active WHERE a.singleton AND p.active AND p.role='superuser')
 OR (SELECT count(*) FROM public.app_users)<>1 OR (SELECT count(*) FROM public.profiles)<>1
 OR (SELECT count(*) FROM private.e1_role_permissions WHERE role_slug='superuser')<>16
 OR (SELECT count(*) FROM private.e1_task_permission_scopes WHERE role_slug='superuser' AND scope='all')<>16
 OR EXISTS(SELECT 1 FROM private.e1_task_permission_processes WHERE role_slug='superuser')
 OR EXISTS(SELECT 1 FROM storage.objects)
 THEN RAISE EXCEPTION 'Preview reset preconditions differ; abort' USING ERRCODE='55000'; END IF;
END $guard$;
TRUNCATE TABLE
 private.crm_board_acl_fields,private.crm_board_acl_operations,private.crm_board_acl_stage_operations,
 private.crm_board_acl_transitions,private.crm_board_acl_profiles,private.crm_global_permission_overrides,
 private.crm_analytics_publication_events,private.crm_analytics_library,private.crm_analytics_reports,
 private.crm_board_view_assignments,private.crm_board_views,private.crm_board_shared_views,
 private.crm_board_audience,private.crm_board_stage_map,private.crm_board_columns,private.crm_board_role_grants,
 private.crm_primary_boards,private.crm_boards,
 private.crm_request_creation_keys,private.crm_request_events,private.crm_request_field_values,
 private.crm_request_responsibles,private.crm_request_participants,private.crm_request_transition_approvals,
 private.crm_wip_override_audit,private.crm_requests,private.crm_wip_rule_stages,private.crm_wip_rules,
 private.crm_field_role_access,private.crm_field_stage_access,private.crm_field_definitions,
 private.crm_transition_role_grants,private.crm_process_transitions,private.crm_process_stages,private.crm_process_versions,
 private.e1_task_permission_processes,private.e1_task_context,private.e1_team_members,private.e1_department_members,
 private.e1_teams,private.e1_departments,private.e1_processes,
 private.board_history,private.board_requests,private.config_boards,
 private.task_creation_files,private.task_creation_drafts,private.task_delete_requests,
 public.asset_versions,public.asset_slots,public.review_rejections,public.design_submissions,
 public.task_stage_comment_photos,public.task_stage_comments,public.task_comments,public.task_events,
 public.task_phase_snapshots,public.task_phase_runs,public.test_results,public.tasks,
 public.catalog_products,public.catalog_categories,public.categories,
 public.stylist_library_files,public.stylist_library_folders
 RESTART IDENTITY RESTRICT;
DELETE FROM public.app_roles WHERE NOT is_system AND slug<>'superuser';
-- Bump configuration epoch, retaining administrative history and recording the reset.
DO $audit$
DECLARE owner_id uuid;
BEGIN
 SELECT a.owner_id INTO STRICT owner_id FROM private.e1_admin_state a WHERE a.singleton FOR UPDATE;
 PERFORM private.e1_admin_record(owner_id,'preview.synthetic_data_reset','preview','{}'::jsonb,jsonb_build_object('owner_retained',true,'data_reset',true));
END $audit$;
