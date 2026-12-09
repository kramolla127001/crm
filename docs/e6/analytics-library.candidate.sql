-- E6.4b/5a: independent publication capabilities, personal/shared analytics library.
INSERT INTO public.app_permissions(key,label,group_name) VALUES
 ('analytics.publish_reports','Публиковать общие отчёты','Аналитика'),
 ('analytics.publish_dashboards','Публиковать общие дашборды','Аналитика') ON CONFLICT(key) DO NOTHING;
CREATE OR REPLACE FUNCTION private.e1_admin_set_task_grant(p_token text, p_expected_revision bigint, p_role text, p_key text, p_scopes text[], p_processes uuid[])
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid;
 v_scopes text[];
 v_processes uuid[];
 v_old jsonb;
 v_new jsonb;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF p_role IS NULL OR p_role IN ('superuser','pending') OR NOT EXISTS (
  SELECT 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system
 ) THEN RAISE EXCEPTION 'Protected or unknown role' USING errcode='42501'; END IF;
 -- Lock target role to serialize concurrent E1 changes with legacy role edits.
 PERFORM 1 FROM public.app_roles r WHERE r.slug=p_role AND NOT r.is_system FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Role changed' USING errcode='40001'; END IF;
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
 IF p_key IN ('analytics.publish_reports','analytics.publish_dashboards') AND (p_scopes<>ARRAY[]::text[] AND p_scopes<>ARRAY['all']::text[] OR cardinality(p_processes)<>0) THEN RAISE EXCEPTION 'Publication permission is global capability' USING errcode='22023';END IF;
 IF p_key='tasks.create' AND 'assigned'=ANY(p_scopes) THEN RAISE EXCEPTION 'Assignment scope is invalid for creation' USING errcode='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT s ORDER BY s),ARRAY[]::text[]) INTO v_scopes FROM unnest(p_scopes) s;
 SELECT coalesce(array_agg(DISTINCT p ORDER BY p),ARRAY[]::uuid[]) INTO v_processes FROM unnest(p_processes) p;
 IF ('process'=ANY(v_scopes)) IS DISTINCT FROM (cardinality(v_processes)>0)
 OR EXISTS(SELECT 1 FROM unnest(v_processes) p WHERE NOT EXISTS(
  SELECT 1 FROM private.e1_processes pr WHERE pr.id=p AND pr.active
 )) THEN RAISE EXCEPTION 'Invalid process selection' USING errcode='22023'; END IF;
 SELECT jsonb_build_object(
  'granted',EXISTS(SELECT 1 FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key),
  'scopes',coalesce((SELECT jsonb_agg(scope ORDER BY scope) FROM private.e1_task_permission_scopes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb),
  'processes',coalesce((SELECT jsonb_agg(process_id ORDER BY process_id) FROM private.e1_task_permission_processes WHERE role_slug=p_role AND permission_key=p_key),'[]'::jsonb)
 ) INTO v_old;
 -- Delete/recreate this operation only. FK cascades remove previous scope data.
 -- The E1 grant table is isolated from legacy unscoped authorization.
 -- Do not enable cloud endpoints until the adapter and replay are validated.
 DELETE FROM private.e1_role_permissions WHERE role_slug=p_role AND permission_key=p_key;
 IF cardinality(v_scopes)>0 THEN
  INSERT INTO private.e1_role_permissions(role_slug,permission_key) VALUES(p_role,p_key);
  INSERT INTO private.e1_task_permission_scopes(role_slug,permission_key,scope)
   SELECT p_role,p_key,s FROM unnest(v_scopes) s;
  INSERT INTO private.e1_task_permission_processes(role_slug,permission_key,process_id)
   SELECT p_role,p_key,p FROM unnest(v_processes) p;
 END IF;
 v_new:=jsonb_build_object('granted',cardinality(v_scopes)>0,'scopes',to_jsonb(v_scopes),'processes',to_jsonb(v_processes));
 RETURN private.e1_admin_record(v_actor,'e1.task_grant.set',p_role||':'||p_key,v_old,v_new);
END;
$function$;
CREATE OR REPLACE FUNCTION private.crm_role_supported_operations()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view','analytics.publish_reports','analytics.publish_dashboards']::text[]; $function$;

CREATE OR REPLACE FUNCTION public.local_crm_role_admin_get(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_revision bigint;
BEGIN
 SELECT revision INTO v_revision FROM private.e1_admin_state WHERE singleton;
 PERFORM private.e1_admin_guard(p_token,v_revision);
 RETURN jsonb_build_object('configuration_revision',v_revision::text,
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('slug',r.slug,'name',r.name,'active',r.active,
 'grants',coalesce((SELECT jsonb_agg(jsonb_build_object('key',g.permission_key,
 'scopes',coalesce((SELECT jsonb_agg(s.scope ORDER BY s.scope) FROM private.e1_task_permission_scopes s WHERE s.role_slug=r.slug AND s.permission_key=g.permission_key),'[]'::jsonb),
 'processes',coalesce((SELECT jsonb_agg(p.process_id ORDER BY p.process_id) FROM private.e1_task_permission_processes p WHERE p.role_slug=r.slug AND p.permission_key=g.permission_key),'[]'::jsonb))
 ORDER BY g.permission_key) FROM private.e1_role_permissions g WHERE g.role_slug=r.slug),'[]'::jsonb))
 ORDER BY r.name,r.slug) FROM public.app_roles r WHERE NOT r.is_system),'[]'::jsonb),
 'operations',coalesce((SELECT jsonb_agg(jsonb_build_object('key',p.key,'label',p.label,'group',p.group_name,
 'scopes',CASE WHEN p.key IN ('analytics.publish_reports','analytics.publish_dashboards') THEN '["all"]'::jsonb WHEN p.key='tasks.create' THEN '["created","team","department","process","all"]'::jsonb
 ELSE '["created","assigned","team","department","process","all"]'::jsonb END)
 ORDER BY array_position(private.crm_role_supported_operations(),p.key)) FROM public.app_permissions p
 WHERE p.key=ANY(private.crm_role_supported_operations())),'[]'::jsonb),
 'processes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'active',p.active)
 ORDER BY p.name,p.id) FROM private.e1_processes p),'[]'::jsonb));
END;
$f$;

CREATE TABLE private.crm_analytics_library(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 kind text NOT NULL CHECK(kind IN ('report','dashboard')),
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 120 AND name=btrim(name) AND name !~ '[[:cntrl:]]'),
 definition jsonb NOT NULL CHECK(jsonb_typeof(definition)='object'),
 audience jsonb NOT NULL DEFAULT '{"mode":"personal","roles":[],"teams":[],"departments":[]}' CHECK(jsonb_typeof(audience)='object'),
 archived boolean NOT NULL DEFAULT false,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX crm_analytics_library_name ON private.crm_analytics_library(owner_id,kind,lower(name)) WHERE NOT archived;
CREATE INDEX crm_analytics_library_owner ON private.crm_analytics_library(owner_id,id);
ALTER TABLE private.crm_analytics_library ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_analytics_library FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE private.crm_analytics_publication_events(
 item_id uuid NOT NULL REFERENCES private.crm_analytics_library(id),
 revision bigint NOT NULL,
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 action text NOT NULL CHECK(action IN ('create','update','publish','withdraw','archive','restore')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(item_id,revision)
);
ALTER TABLE private.crm_analytics_publication_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_analytics_publication_events FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_can_publish_analytics(p_user uuid,p_kind text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN private.e1_role_permissions g ON g.role_slug=r.slug
 JOIN private.e1_task_permission_scopes s ON s.role_slug=g.role_slug AND s.permission_key=g.permission_key AND s.scope='all'
 WHERE p.id=p_user AND p.active
 AND EXISTS(SELECT 1 FROM private.e1_role_permissions v WHERE v.role_slug=r.slug AND v.permission_key='analytics.canonical_view')
 AND g.permission_key=CASE p_kind WHEN 'report' THEN 'analytics.publish_reports' WHEN 'dashboard' THEN 'analytics.publish_dashboards' END)
$f$;
REVOKE ALL ON FUNCTION private.crm_can_publish_analytics(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_analytics_audience(a jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE k text; v jsonb; total int:=0;
BEGIN
 IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR pg_column_size(a)>16384 OR NOT(a ?& ARRAY['mode','roles','teams','departments']) OR (a-ARRAY['mode','roles','teams','departments'])<>'{}'::jsonb
 OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('personal','all','selected') THEN RAISE EXCEPTION 'Invalid audience' USING errcode='22023';END IF;
 FOREACH k IN ARRAY ARRAY['roles','teams','departments'] LOOP
  IF jsonb_typeof(a->k) IS DISTINCT FROM 'array' OR jsonb_array_length(a->k)>50 THEN RAISE EXCEPTION 'Invalid audience list' USING errcode='22023';END IF;
  total:=total+jsonb_array_length(a->k);
  IF (SELECT count(DISTINCT value) FROM jsonb_array_elements(a->k))<>jsonb_array_length(a->k) THEN RAISE EXCEPTION 'Duplicate audience member' USING errcode='22023';END IF;
  FOR v IN SELECT value FROM jsonb_array_elements(a->k) LOOP
   IF jsonb_typeof(v) IS DISTINCT FROM 'string' OR NOT (CASE k
    WHEN 'roles' THEN EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=v#>>'{}' AND r.active AND NOT r.is_system)
    WHEN 'teams' THEN EXISTS(SELECT 1 FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.id::text=v#>>'{}' AND t.active)
    ELSE EXISTS(SELECT 1 FROM private.e1_departments d WHERE d.id::text=v#>>'{}' AND d.active) END)
   THEN RAISE EXCEPTION 'Invalid audience member' USING errcode='22023';END IF;
  END LOOP;
 END LOOP;
 IF total>50 OR (a->>'mode'='selected') IS DISTINCT FROM (total>0) THEN RAISE EXCEPTION 'Invalid audience selection' USING errcode='22023';END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_analytics_audience(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_analytics_definition(p_kind text,p_definition jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE tile jsonb;
BEGIN
 IF jsonb_typeof(p_definition) IS DISTINCT FROM 'object' OR pg_column_size(p_definition)>65536 THEN RAISE EXCEPTION 'Invalid analytics definition' USING errcode='22023';END IF;
 IF p_kind='report' THEN PERFORM private.crm_validate_report_config(p_definition);RETURN;END IF;
 IF p_kind IS DISTINCT FROM 'dashboard' OR NOT(p_definition ?& ARRAY['version','tiles']) OR (p_definition-ARRAY['version','tiles'])<>'{}'::jsonb OR p_definition->'version' IS DISTINCT FROM '1'::jsonb OR jsonb_typeof(p_definition->'tiles') IS DISTINCT FROM 'array' OR jsonb_array_length(p_definition->'tiles') NOT BETWEEN 1 AND 6 THEN RAISE EXCEPTION 'Invalid dashboard' USING errcode='22023';END IF;
 FOR tile IN SELECT value FROM jsonb_array_elements(p_definition->'tiles') LOOP
  IF jsonb_typeof(tile) IS DISTINCT FROM 'object' OR NOT(tile ?& ARRAY['id','title','width','config']) OR (tile-ARRAY['id','title','width','config'])<>'{}'::jsonb
   OR jsonb_typeof(tile->'id') IS DISTINCT FROM 'string' OR tile->>'id' !~ '^[A-Za-z0-9_-]{1,64}$'
   OR jsonb_typeof(tile->'title') IS DISTINCT FROM 'string' OR length(tile->>'title') NOT BETWEEN 1 AND 120 OR tile->>'title'<>btrim(tile->>'title') OR tile->>'title' ~ '[[:cntrl:]]'
   OR jsonb_typeof(tile->'width') IS DISTINCT FROM 'string' OR tile->>'width' NOT IN ('half','full') THEN RAISE EXCEPTION 'Invalid dashboard tile' USING errcode='22023';END IF;
  PERFORM private.crm_validate_report_config(tile->'config');
 END LOOP;
 IF (SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(p_definition->'tiles') x)<>jsonb_array_length(p_definition->'tiles') THEN RAISE EXCEPTION 'Duplicate tile identity' USING errcode='22023';END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_analytics_definition(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_analytics_audience_matches(p_user uuid,a jsonb)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT EXISTS(SELECT 1 FROM public.profiles p JOIN public.app_roles r ON r.slug=p.role AND r.active WHERE p.id=p_user AND p.active AND
 (a->>'mode'='all' OR (a->>'mode'='selected' AND (
 (a->'roles')?p.role
 OR EXISTS(SELECT 1 FROM private.e1_team_members m JOIN private.e1_teams t ON t.id=m.team_id AND t.active JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE m.user_id=p.id AND m.active AND (a->'teams')?t.id::text)
 OR EXISTS(SELECT 1 FROM private.e1_department_members m JOIN private.e1_departments d ON d.id=m.department_id AND d.active WHERE m.user_id=p.id AND m.active AND (a->'departments')?d.id::text)))))
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_audience_matches(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_analytics_library_visible(p_user uuid,r private.crm_analytics_library)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT r.owner_id=p_user OR (NOT r.archived AND private.crm_can_publish_analytics(r.owner_id,r.kind) AND private.crm_analytics_audience_matches(p_user,r.audience))
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_library_visible(uuid,private.crm_analytics_library) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_analytics_library_snapshot(p_user uuid,r private.crm_analytics_library)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object('id',r.id,'kind',r.kind,'name',r.name,'definition',r.definition,'shared',r.audience->>'mode'<>'personal','archived',r.archived,'revision',r.revision::text,'owned',r.owner_id=p_user,'audience',CASE WHEN r.owner_id=p_user THEN r.audience ELSE NULL END)
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_library_snapshot(uuid,private.crm_analytics_library) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_library_list(p_token text,p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb;
BEGIN
 WITH page AS MATERIALIZED(SELECT r AS item,r.id FROM private.crm_analytics_library r WHERE (p_after IS NULL OR r.id>p_after) AND private.crm_analytics_library_visible(actor,r) ORDER BY r.id LIMIT 51),
 items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(private.crm_analytics_library_snapshot(actor,item) ORDER BY id),'[]'::jsonb),
 'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END,
 'can_publish_reports',private.crm_can_publish_analytics(actor,'report'),'can_publish_dashboards',private.crm_can_publish_analytics(actor,'dashboard')) INTO result FROM items;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_list(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_list(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_analytics_audience_options(p_token text,p_kind text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token);
BEGIN
 IF NOT private.crm_can_publish_analytics(actor,p_kind) THEN RAISE EXCEPTION 'Publication denied' USING errcode='42501';END IF;
 -- Bounded directory metadata; explicit publication capability is required.
 IF (SELECT count(*) FROM public.app_roles WHERE active AND NOT is_system)>200 OR (SELECT count(*) FROM private.e1_departments WHERE active)>200 OR (SELECT count(*) FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.active)>200 THEN RAISE EXCEPTION 'Audience directory limit' USING errcode='22023';END IF;
 RETURN jsonb_build_object(
 'roles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',slug,'name',name) ORDER BY name,slug) FROM public.app_roles WHERE active AND NOT is_system),'[]'::jsonb),
 'teams',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.name||' · '||d.name) ORDER BY d.name,t.name,t.id) FROM private.e1_teams t JOIN private.e1_departments d ON d.id=t.department_id AND d.active WHERE t.active),'[]'::jsonb),
 'departments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY name,id) FROM private.e1_departments WHERE active),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_audience_options(text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_audience_options(text,text) TO service_role;

CREATE FUNCTION public.local_crm_analytics_library_save(p_token text,p_id uuid,p_revision bigint,p_kind text,p_name text,p_definition jsonb,p_audience jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_library%ROWTYPE; nm text:=btrim(p_name); action text;
BEGIN
 IF p_kind IS NULL OR p_kind NOT IN ('report','dashboard') OR nm IS NULL OR length(nm) NOT BETWEEN 1 AND 120 OR nm ~ '[[:cntrl:]]' OR (p_id IS NULL)<>(p_revision IS NULL) OR p_revision<0 THEN RAISE EXCEPTION 'Invalid library identity' USING errcode='22023';END IF;
 PERFORM private.crm_validate_analytics_definition(p_kind,p_definition);
 PERFORM private.crm_validate_analytics_audience(p_audience);
 IF p_audience->>'mode'<>'personal' AND NOT private.crm_can_publish_analytics(actor,p_kind) THEN RAISE EXCEPTION 'Publication denied' USING errcode='42501';END IF;
 IF p_id IS NULL THEN
  IF (SELECT count(*) FROM private.crm_analytics_library WHERE owner_id=actor)>=100 OR (SELECT count(*) FROM private.crm_analytics_library WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Library limit' USING errcode='22023';END IF;
  INSERT INTO private.crm_analytics_library(owner_id,kind,name,definition,audience) VALUES(actor,p_kind,nm,p_definition,p_audience) RETURNING * INTO r;
  action:=CASE WHEN p_audience->>'mode'='personal' THEN 'create' ELSE 'publish' END;
 ELSE
  SELECT * INTO r FROM private.crm_analytics_library WHERE id=p_id AND owner_id=actor AND NOT archived AND kind=p_kind FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Library item unavailable' USING errcode='42501';END IF;
  IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Library item changed' USING errcode='40001';END IF;
  IF (r.name,r.definition,r.audience) IS NOT DISTINCT FROM (nm,p_definition,p_audience) THEN RETURN private.crm_analytics_library_snapshot(actor,r);END IF;
  action:=CASE WHEN p_audience->>'mode'<>'personal' THEN 'publish' WHEN r.audience->>'mode'<>'personal' THEN 'withdraw' ELSE 'update' END;
  UPDATE private.crm_analytics_library SET name=nm,definition=p_definition,audience=p_audience,revision=revision+1,updated_at=clock_timestamp() WHERE id=p_id RETURNING * INTO r;
 END IF;
 INSERT INTO private.crm_analytics_publication_events(item_id,revision,actor_id,action) VALUES(r.id,r.revision,actor,action);
 RETURN private.crm_analytics_library_snapshot(actor,r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_save(text,uuid,bigint,text,text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_save(text,uuid,bigint,text,text,jsonb,jsonb) TO service_role;

CREATE FUNCTION public.local_crm_analytics_library_archive(p_token text,p_id uuid,p_revision bigint,p_archived boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_library%ROWTYPE;
BEGIN
 IF p_revision IS NULL OR p_revision<0 OR p_archived IS NULL THEN RAISE EXCEPTION 'Invalid archive request' USING errcode='22023';END IF;
 SELECT * INTO r FROM private.crm_analytics_library WHERE id=p_id AND owner_id=actor FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Library item unavailable' USING errcode='42501';END IF;
 IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Library item changed' USING errcode='40001';END IF;
 IF r.archived=p_archived THEN RETURN private.crm_analytics_library_snapshot(actor,r);END IF;
 IF NOT p_archived THEN
  IF r.audience->>'mode'<>'personal' AND NOT private.crm_can_publish_analytics(actor,r.kind) THEN RAISE EXCEPTION 'Publication denied' USING errcode='42501';END IF;
  PERFORM private.crm_validate_analytics_audience(r.audience);
  IF (SELECT count(*) FROM private.crm_analytics_library WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Library limit' USING errcode='22023';END IF;
 END IF;
 UPDATE private.crm_analytics_library SET archived=p_archived,revision=revision+1,updated_at=clock_timestamp() WHERE id=p_id RETURNING * INTO r;
 INSERT INTO private.crm_analytics_publication_events(item_id,revision,actor_id,action) VALUES(r.id,r.revision,actor,CASE WHEN p_archived THEN 'archive' ELSE 'restore' END);
 RETURN private.crm_analytics_library_snapshot(actor,r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_archive(text,uuid,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_archive(text,uuid,bigint,boolean) TO service_role;

-- Dashboard filters are temporary, never modify a definition or its grants.
CREATE FUNCTION private.crm_dashboard_filter_config(cfg jsonb,filters jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF filters IS NULL THEN RETURN cfg;END IF;
 IF jsonb_typeof(filters) IS DISTINCT FROM 'object' OR pg_column_size(filters)>1024 OR (filters-ARRAY['period','from','until','process_id'])<>'{}'::jsonb THEN
  RAISE EXCEPTION 'Invalid dashboard filters' USING errcode='22023';END IF;
 IF filters?'period' THEN
  IF jsonb_typeof(filters->'period') IS DISTINCT FROM 'string' OR filters->>'period' NOT IN ('fixed','current_month','previous_month','last_7_days','last_30_days') THEN RAISE EXCEPTION 'Invalid dashboard period' USING errcode='22023';END IF;
  IF filters->>'period'='fixed' THEN
   IF jsonb_typeof(filters->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(filters->'until') IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'Invalid dashboard dates' USING errcode='22023';END IF;
  ELSIF filters?'from' OR filters?'until' THEN RAISE EXCEPTION 'Unexpected dashboard dates' USING errcode='22023';END IF;
 ELSIF filters?'from' OR filters?'until' THEN RAISE EXCEPTION 'Missing dashboard period' USING errcode='22023';END IF;
 IF filters?'process_id' THEN
  IF jsonb_typeof(filters->'process_id') IS DISTINCT FROM 'string' OR filters->>'process_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN RAISE EXCEPTION 'Invalid dashboard process' USING errcode='22023';END IF;
  IF cfg->>'process_id' IS NOT NULL AND cfg->>'process_id'<>filters->>'process_id' THEN RAISE EXCEPTION 'Dashboard process conflicts with tile' USING errcode='22023';END IF;
 END IF;
 RETURN cfg||filters;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_dashboard_filter_config(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Shared resolver: calculation and every drilldown page use identical audience/revision checks.
CREATE FUNCTION private.crm_library_effective_config(p_token text,p_id uuid,p_revision bigint,p_tile text,p_filters jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); r private.crm_analytics_library%ROWTYPE; cfg jsonb;
BEGIN
 SELECT * INTO r FROM private.crm_analytics_library WHERE id=p_id AND NOT archived AND private.crm_analytics_library_visible(actor,crm_analytics_library);
 IF NOT FOUND THEN RAISE EXCEPTION 'Library item unavailable' USING errcode='42501';END IF;
 IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Library item changed' USING errcode='40001';END IF;
 IF r.kind='report' AND p_tile IS NULL THEN cfg:=r.definition;
 ELSIF r.kind='dashboard' AND p_tile IS NOT NULL THEN SELECT t->'config' INTO cfg FROM jsonb_array_elements(r.definition->'tiles') t WHERE t->>'id'=p_tile;END IF;
 IF cfg IS NULL THEN RAISE EXCEPTION 'Invalid tile' USING errcode='22023';END IF;
 IF p_filters IS NOT NULL AND r.kind<>'dashboard' THEN RAISE EXCEPTION 'Filters require a dashboard' USING errcode='22023';END IF;
 cfg:=private.crm_dashboard_filter_config(cfg,p_filters);
 RETURN cfg;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_library_effective_config(text,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_library_run(p_token text,p_id uuid,p_revision bigint,p_tile text DEFAULT NULL,p_filters jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE cfg jsonb;
BEGIN
 cfg:=private.crm_library_effective_config(p_token,p_id,p_revision,p_tile,p_filters);
 RETURN jsonb_build_object('config',cfg,'result',public.local_crm_report_run(p_token,cfg));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_run(text,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_run(text,uuid,bigint,text,jsonb) TO service_role;

-- The browser cannot supply a replacement report config or a historical relative-period clock.
CREATE FUNCTION public.local_crm_analytics_library_drilldown(p_token text,p_id uuid,p_revision bigint,p_tile text,p_filters jsonb,p_from date,p_until date,p_zone text,p_metric text,p_bucket jsonb,p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE cfg jsonb; zone text; a date; b date; bounds date[];
BEGIN
 cfg:=private.crm_library_effective_config(p_token,p_id,p_revision,p_tile,p_filters);
 PERFORM private.crm_validate_report_config(cfg);
 IF cfg->>'mode'<>'cohort' THEN RAISE EXCEPTION 'Unsupported drilldown mode' USING errcode='22023';END IF;
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 IF p_zone IS DISTINCT FROM zone THEN RAISE EXCEPTION 'Reporting timezone changed' USING errcode='40001';END IF;
 a:=(cfg->>'from')::date;b:=(cfg->>'until')::date;
 IF coalesce(cfg->>'period','fixed')<>'fixed' THEN
  bounds:=private.crm_report_relative_bounds(cfg->>'period',statement_timestamp(),zone);
  a:=bounds[1];b:=bounds[2];
 END IF;
 IF p_from IS DISTINCT FROM a OR p_until IS DISTINCT FROM b THEN RAISE EXCEPTION 'Report period changed; recalculate' USING errcode='40001';END IF;
 cfg:=cfg||jsonb_build_object('period','fixed','from',a,'until',b);
 RETURN public.local_crm_report_drilldown(p_token,cfg,zone,p_metric,p_bucket,p_after);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,uuid) TO service_role;
