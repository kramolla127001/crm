-- E4.1 typed, version-bound fields. No default grants or field seeds.
CREATE TABLE private.crm_field_definitions (
 version_id uuid NOT NULL REFERENCES private.crm_process_versions(id),
 field_key text NOT NULL CHECK(field_key ~ '^[a-z][a-z0-9_]{0,62}$'),
 label text NOT NULL CHECK(length(btrim(label)) BETWEEN 1 AND 120),
 kind text NOT NULL CHECK(kind IN ('text','multiline','integer','decimal','boolean','date','select')),
 position integer NOT NULL CHECK(position BETWEEN 0 AND 99),
 options jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(options)='array'),
 PRIMARY KEY(version_id,field_key), UNIQUE(version_id,position)
);
CREATE TABLE private.crm_field_role_access (
 version_id uuid NOT NULL,field_key text NOT NULL,role_slug text NOT NULL REFERENCES public.app_roles(slug),
 can_edit boolean NOT NULL DEFAULT false,
 PRIMARY KEY(version_id,field_key,role_slug),
 FOREIGN KEY(version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key) ON DELETE CASCADE
);
ALTER TABLE private.crm_requests ADD CONSTRAINT crm_request_id_version_unique UNIQUE(id,version_id);
CREATE TABLE private.crm_request_field_values (
 request_id uuid NOT NULL,version_id uuid NOT NULL,field_key text NOT NULL,value jsonb NOT NULL CHECK(value<>'null'::jsonb),
 PRIMARY KEY(request_id,field_key),
 FOREIGN KEY(request_id,version_id) REFERENCES private.crm_requests(id,version_id),
 FOREIGN KEY(version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key)
);
ALTER TABLE private.crm_field_definitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_field_role_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.crm_request_field_values ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_field_definitions,private.crm_field_role_access,private.crm_request_field_values FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_field_definition_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_field_definitions FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();
CREATE TRIGGER crm_field_role_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_field_role_access FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

-- Canonical JSON values. Integer/decimal values are strings, never JS floats;
-- ISO calendar dates, boolean, plain text, or explicit select option ID.
CREATE FUNCTION private.crm_field_value_valid(p_kind text,p_options jsonb,p_value jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE t text; d date;
BEGIN
 IF p_value IS NULL OR p_value='null'::jsonb THEN RETURN false; END IF;
 IF p_kind='boolean' THEN RETURN jsonb_typeof(p_value)='boolean'; END IF;
 IF jsonb_typeof(p_value)<>'string' THEN RETURN false; END IF;
 t:=p_value#>>'{}';
 CASE p_kind
 WHEN 'text' THEN RETURN length(t) BETWEEN 1 AND 500 AND t !~ '[[:cntrl:]]' AND length(btrim(t))>0;
 WHEN 'multiline' THEN RETURN length(t) BETWEEN 1 AND 10000 AND length(btrim(t))>0;
 WHEN 'integer' THEN RETURN t ~ '^-?(0|[1-9][0-9]{0,17})$' AND t<>'-0';
 WHEN 'decimal' THEN RETURN t ~ '^-?(0|[1-9][0-9]{0,17})([.][0-9]{1,6})?$' AND t !~ '^-0([.]0+)?$';
 WHEN 'date' THEN
  IF t !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RETURN false; END IF;
  BEGIN d:=t::date; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RETURN false; END;
  RETURN to_char(d,'YYYY-MM-DD')=t;
 WHEN 'select' THEN RETURN EXISTS(SELECT 1 FROM jsonb_array_elements(p_options) x WHERE x->>'id'=t);
 ELSE RETURN false;
 END CASE;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_value_valid(text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_value_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f private.crm_field_definitions%ROWTYPE;
BEGIN
 SELECT * INTO f FROM private.crm_field_definitions WHERE version_id=NEW.version_id AND field_key=NEW.field_key;
 IF NOT FOUND OR NOT private.crm_field_value_valid(f.kind,f.options,NEW.value) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_value_guard() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_field_value_typed BEFORE INSERT OR UPDATE ON private.crm_request_field_values FOR EACH ROW EXECUTE FUNCTION private.crm_field_value_guard();
CREATE TRIGGER crm_field_invalidate_approvals AFTER INSERT OR UPDATE OR DELETE ON private.crm_request_field_values FOR EACH ROW EXECUTE FUNCTION private.crm_invalidate_transition_approvals();

CREATE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR jsonb_typeof(f->'options') IS DISTINCT FROM 'array'
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options');
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  pos:=pos+1;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_replace(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
INSERT INTO public.app_permissions(key,label,group_name) VALUES('requests.edit_fields','Изменять пользовательские поля заявки','Заявки') ON CONFLICT(key) DO NOTHING;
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
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields']))
 OR NOT EXISTS(SELECT 1 FROM public.app_permissions WHERE key=p_key) THEN
  RAISE EXCEPTION 'Unsupported scoped operation' USING errcode='22023';
 END IF;
 IF p_scopes IS NULL OR p_processes IS NULL OR array_position(p_scopes,NULL) IS NOT NULL
 OR array_position(p_processes,NULL) IS NOT NULL
 OR EXISTS(SELECT 1 FROM unnest(p_scopes) s WHERE s NOT IN ('created','assigned','team','department','process','all')) THEN
  RAISE EXCEPTION 'Invalid scope selection' USING errcode='22023';
 END IF;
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
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields']::text[]; $function$;



CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'allowed_roles',coalesce((
     SELECT jsonb_agg(g.role_slug ORDER BY g.role_slug)
     FROM private.crm_transition_role_grants g WHERE g.version_id=e.version_id
      AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id),'[]'::jsonb))
    ORDER BY e.from_stage_id,e.to_stage_id)
   FROM private.crm_process_transitions e WHERE e.version_id=v.id),'[]'::jsonb))
 FROM private.crm_process_versions v JOIN private.e1_processes p ON p.id=v.process_id
 WHERE v.id=p_version;
$f$;
REVOKE ALL ON FUNCTION private.crm_graph_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_process_draft_save(
 p_token text,p_expected_revision bigint,p_process uuid,p_version uuid,p_name text,p_graph jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE
 v_actor uuid; v_process uuid:=p_process; v_version uuid:=p_version;
 v_old jsonb:='null'::jsonb; v_new jsonb; v_revision bigint;
 v_no integer; v_published timestamptz;
 v_s jsonb; v_e jsonb; v_role jsonb; v_position integer:=0;
 v_uuid_pattern constant text:='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 IF jsonb_typeof(p_graph) IS DISTINCT FROM 'object'
 OR pg_column_size(p_graph)>524288
 OR jsonb_typeof(p_graph->'stages') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_graph->'transitions') IS DISTINCT FROM 'array'
 OR (p_graph-ARRAY['stages','transitions','fields'])<>'{}'::jsonb
 THEN RAISE EXCEPTION 'Invalid graph payload' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_graph->'stages')>32 OR jsonb_array_length(p_graph->'transitions')>992
 THEN RAISE EXCEPTION 'Graph size limit exceeded' USING errcode='22023'; END IF;
 -- Validate types before casts; reject unknown fields rather than silently
 -- dropping a condition or interpreting a client-supplied authorization.
 FOR v_s IN SELECT value FROM jsonb_array_elements(p_graph->'stages') LOOP
  IF jsonb_typeof(v_s) IS DISTINCT FROM 'object'
   OR (v_s-ARRAY['id','name','is_initial','is_terminal','responsible_required'])<>'{}'::jsonb
   OR jsonb_typeof(v_s->'id') IS DISTINCT FROM 'string'
   OR (v_s->>'id') !~* v_uuid_pattern
   OR jsonb_typeof(v_s->'name') IS DISTINCT FROM 'string'
   OR length(btrim(v_s->>'name')) NOT BETWEEN 1 AND 120
   OR jsonb_typeof(v_s->'is_initial') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_s->'is_terminal') IS DISTINCT FROM 'boolean'
   OR (v_s ? 'responsible_required' AND jsonb_typeof(v_s->'responsible_required') IS DISTINCT FROM 'boolean')
   OR ((v_s->>'is_terminal')::boolean AND coalesce((v_s->>'responsible_required')::boolean,false))
  THEN RAISE EXCEPTION 'Invalid stage' USING errcode='22023'; END IF;
 END LOOP;
 FOR v_e IN SELECT value FROM jsonb_array_elements(p_graph->'transitions') LOOP
  IF jsonb_typeof(v_e) IS DISTINCT FROM 'object'
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count'])<>'{}'::jsonb
   OR jsonb_typeof(v_e->'from_stage_id') IS DISTINCT FROM 'string'
   OR jsonb_typeof(v_e->'to_stage_id') IS DISTINCT FROM 'string'
   OR (v_e->>'from_stage_id') !~* v_uuid_pattern OR (v_e->>'to_stage_id') !~* v_uuid_pattern
   OR jsonb_typeof(v_e->'require_description') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_participant') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'require_confirmation') IS DISTINCT FROM 'boolean'
   OR jsonb_typeof(v_e->'allowed_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid transition' USING errcode='22023'; END IF;
  IF (v_e ? 'completion_mode' AND (jsonb_typeof(v_e->'completion_mode') IS DISTINCT FROM 'string' OR v_e->>'completion_mode' NOT IN ('none','one','all','count')))
   OR (coalesce(v_e->>'completion_mode','none')='count' AND (jsonb_typeof(v_e->'completion_count') IS DISTINCT FROM 'number' OR NOT ((v_e->>'completion_count') ~ '^[1-9][0-9]{0,2}$')))
   OR (coalesce(v_e->>'completion_mode','none')<>'count' AND v_e->'completion_count' IS NOT NULL AND v_e->'completion_count'<>'null'::jsonb)
  THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF coalesce(v_e->>'completion_mode','none')='count' AND (v_e->>'completion_count')::integer>100 THEN RAISE EXCEPTION 'Invalid completion condition' USING errcode='22023'; END IF;
  IF jsonb_array_length(v_e->'allowed_roles')>256 THEN RAISE EXCEPTION 'Too many roles' USING errcode='22023'; END IF;
  FOR v_role IN SELECT value FROM jsonb_array_elements(v_e->'allowed_roles') LOOP
   IF jsonb_typeof(v_role) IS DISTINCT FROM 'string'
   OR NOT EXISTS(SELECT 1 FROM public.app_roles r WHERE r.slug=v_role#>>'{}' AND r.active AND NOT r.is_system)
   THEN RAISE EXCEPTION 'Invalid transition role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;

 IF v_process IS NULL THEN
  IF v_version IS NOT NULL OR p_name IS NULL OR length(btrim(p_name)) NOT BETWEEN 1 AND 120
  THEN RAISE EXCEPTION 'Invalid new process' USING errcode='22023'; END IF;
  v_process:=gen_random_uuid();
  INSERT INTO private.e1_processes(id,name) VALUES(v_process,btrim(p_name));
 ELSE
  IF p_name IS NOT NULL THEN RAISE EXCEPTION 'Process rename is a separate operation' USING errcode='22023'; END IF;
  PERFORM 1 FROM private.e1_processes WHERE id=v_process AND active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Process unavailable' USING errcode='55000'; END IF;
 END IF;
 IF v_version IS NULL THEN
  SELECT coalesce(max(version_no),0)+1 INTO v_no FROM private.crm_process_versions WHERE process_id=v_process;
  INSERT INTO private.crm_process_versions(process_id,version_no) VALUES(v_process,v_no) RETURNING id INTO v_version;
 ELSE
  SELECT published_at INTO v_published FROM private.crm_process_versions
   WHERE id=v_version AND process_id=v_process FOR UPDATE;
  IF NOT FOUND OR v_published IS NOT NULL OR EXISTS(
   SELECT 1 FROM private.crm_requests WHERE version_id=v_version)
  THEN RAISE EXCEPTION 'Draft unavailable' USING errcode='55000'; END IF;
  v_old:=private.crm_graph_snapshot(v_version);
  -- Replace only this isolated draft. Any constraint failure rolls back the
  -- entire save, including deletions, grant changes and configuration audit.
  DELETE FROM private.crm_transition_role_grants WHERE version_id=v_version;
  DELETE FROM private.crm_process_transitions WHERE version_id=v_version;
  DELETE FROM private.crm_process_stages WHERE version_id=v_version;
 END IF;
 FOR v_s IN SELECT value FROM jsonb_array_elements(p_graph->'stages') LOOP
  INSERT INTO private.crm_process_stages(id,version_id,name,position,is_initial,is_terminal,responsible_required)
  VALUES((v_s->>'id')::uuid,v_version,btrim(v_s->>'name'),v_position,
   (v_s->>'is_initial')::boolean,(v_s->>'is_terminal')::boolean,coalesce((v_s->>'responsible_required')::boolean,false));
  v_position:=v_position+1;
 END LOOP;
 FOR v_e IN SELECT value FROM jsonb_array_elements(p_graph->'transitions') LOOP
  INSERT INTO private.crm_process_transitions(version_id,from_stage_id,to_stage_id,
   require_description,require_participant,require_confirmation,completion_mode,completion_count)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer);
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) TO service_role;


-- Only explicitly visible fields are serialized. No data or metadata for
-- hidden fields; no implicit field read for owner or assignment.
CREATE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'value',x.value,'editable',editable AND a.can_edit) ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f JOIN private.crm_field_role_access a ON a.version_id=f.version_id AND a.field_key=f.field_key AND a.role_slug=role_id
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id;
 RETURN jsonb_build_object('revision',q.revision::text,'items',items);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_fields(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_fields(text,uuid) TO service_role;

CREATE FUNCTION public.local_crm_request_fields_set(p_token text,p_request uuid,p_expected_revision bigint,p_patch jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; old_val jsonb; f private.crm_field_definitions%ROWTYPE; changed_count integer:=0; rev bigint;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 actor:=private.crm_lock_mutation_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) OR NOT private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 IF q.revision IS DISTINCT FROM p_expected_revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Request is not editable' USING errcode='55000'; END IF;
 IF jsonb_typeof(p_patch) IS DISTINCT FROM 'object' OR pg_column_size(p_patch)>524288 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_patch)) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid field patch' USING errcode='22023'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 -- Validate and authorize the complete patch before any write.
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit WHERE d.version_id=q.version_id AND d.field_key=k;
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF val<>'null'::jsonb AND NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
 END LOOP;
 FOR k,val IN SELECT key,value FROM jsonb_each(p_patch) ORDER BY key LOOP
  SELECT value INTO old_val FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  IF coalesce(old_val,'null'::jsonb)=val THEN CONTINUE; END IF;
  IF val='null'::jsonb THEN DELETE FROM private.crm_request_field_values WHERE request_id=q.id AND field_key=k;
  ELSE INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val)
   ON CONFLICT(request_id,field_key) DO UPDATE SET value=excluded.value; END IF;
  changed_count:=changed_count+1;
 END LOOP;
 IF changed_count=0 THEN RETURN jsonb_build_object('id',q.id,'revision',q.revision::text,'changed',false); END IF;
 UPDATE private.crm_requests SET revision=revision+1,updated_at=clock_timestamp() WHERE id=q.id RETURNING revision INTO rev;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields) VALUES(q.id,actor,rev,'request.custom_fields.updated','{}'::jsonb);
 RETURN jsonb_build_object('id',q.id,'revision',rev::text,'changed',true);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_fields_set(text,uuid,bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_fields_set(text,uuid,bigint,jsonb) TO service_role;
