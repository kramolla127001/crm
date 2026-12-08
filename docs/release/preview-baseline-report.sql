-- READ ONLY. Run against the explicitly selected Preview project or its isolated restored copy.
-- No data values, identities, password hashes, keys or session tokens are returned.
-- Not a backup; fingerprints and counts are only evidence of baseline consistency.
WITH objects AS (
 SELECT 'relation' AS kind,n.nspname||'.'||c.relname AS identity,
  jsonb_build_object('kind',c.relkind,'rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity,'owner',pg_get_userbyid(c.relowner),'acl',c.relacl::text) AS definition
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('public','private') AND c.relkind IN ('r','p','v','m','S','f')
 UNION ALL
 SELECT 'column',n.nspname||'.'||c.relname||'.'||a.attname,
  jsonb_build_object('position',a.attnum,'type',format_type(a.atttypid,a.atttypmod),'notnull',a.attnotnull,'identity',a.attidentity,'generated',a.attgenerated,'default',pg_get_expr(d.adbin,d.adrelid),'acl',a.attacl::text)
 FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 LEFT JOIN pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum
 WHERE n.nspname IN ('public','private') AND c.relkind IN ('r','p','v','m','f') AND a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT 'constraint',n.nspname||'.'||c.relname||'.'||con.conname,jsonb_build_object('definition',pg_get_constraintdef(con.oid),'validated',con.convalidated)
 FROM pg_constraint con JOIN pg_class c ON c.oid=con.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','private')
 UNION ALL
 SELECT 'index',n.nspname||'.'||c.relname,jsonb_build_object('definition',pg_get_indexdef(c.oid),'valid',i.indisvalid)
 FROM pg_index i JOIN pg_class c ON c.oid=i.indexrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','private')
 UNION ALL
 SELECT 'function',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
  jsonb_build_object('definition',pg_get_functiondef(p.oid),'owner',pg_get_userbyid(p.proowner),'acl',p.proacl::text)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','private') AND p.prokind IN ('f','p')
 UNION ALL
 SELECT 'policy',n.nspname||'.'||c.relname||'.'||p.polname,jsonb_build_object('command',p.polcmd,'permissive',p.polpermissive,'roles',(SELECT jsonb_agg(CASE WHEN r=0 THEN 'PUBLIC' ELSE pg_get_userbyid(r) END ORDER BY CASE WHEN r=0 THEN 'PUBLIC' ELSE pg_get_userbyid(r) END) FROM unnest(p.polroles) r),'using',pg_get_expr(p.polqual,p.polrelid),'check',pg_get_expr(p.polwithcheck,p.polrelid))
 FROM pg_policy p JOIN pg_class c ON c.oid=p.polrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','private')
 UNION ALL
 SELECT 'trigger',n.nspname||'.'||c.relname||'.'||t.tgname,jsonb_build_object('definition',pg_get_triggerdef(t.oid),'enabled',t.tgenabled)
 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','private') AND NOT t.tgisinternal
 UNION ALL
 SELECT 'view',n.nspname||'.'||c.relname,jsonb_build_object('definition',pg_get_viewdef(c.oid),'options',c.reloptions)
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','private') AND c.relkind IN ('v','m')
 UNION ALL
 SELECT 'schema',n.nspname,jsonb_build_object('owner',pg_get_userbyid(n.nspowner),'acl',n.nspacl::text) FROM pg_namespace n WHERE n.nspname IN ('public','private')
), grouped AS (
 SELECT kind,count(*) AS object_count,encode(sha256(convert_to(jsonb_agg(jsonb_build_array(identity,definition) ORDER BY identity,definition::text)::text,'UTF8')),'hex') AS fingerprint
 FROM objects GROUP BY kind
)
SELECT jsonb_build_object(
 'report_version',1,
 'server_version',current_setting('server_version'),
 'latest_migration',(SELECT max(version) FROM supabase_migrations.schema_migrations),
 'migration_count',(SELECT count(*) FROM supabase_migrations.schema_migrations),
 'migrations_fingerprint',(SELECT encode(sha256(convert_to(coalesce(jsonb_agg(version ORDER BY version)::text,'[]'),'UTF8')),'hex') FROM supabase_migrations.schema_migrations),
 'schema_fingerprints',(SELECT jsonb_object_agg(kind,jsonb_build_object('count',object_count,'sha256',fingerprint)) FROM grouped),
 'counts',jsonb_build_object(
  'canonical_requests',(SELECT count(*) FROM private.crm_requests),
  'explicit_role_grants',(SELECT count(*) FROM private.e1_role_permissions),
  'local_accounts',(SELECT count(*) FROM public.app_users),
  'auth_accounts',(SELECT count(*) FROM auth.users),
  'storage_buckets',(SELECT count(*) FROM storage.buckets),
  'storage_objects',(SELECT count(*) FROM storage.objects),
  'processes',(SELECT count(*) FROM private.e1_processes),
  'process_versions',(SELECT count(*) FROM private.crm_process_versions),
  'boards',(SELECT count(*) FROM private.crm_boards),
  'legacy_tasks',(SELECT count(*) FROM public.tasks)),
 'e3_absent',to_regclass('private.crm_wip_rules') IS NULL,
 'e4_absent',to_regclass('private.crm_field_definitions') IS NULL
) AS preflight;
