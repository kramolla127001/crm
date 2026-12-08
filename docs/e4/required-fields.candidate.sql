-- E4.2: configurable admission and per-edge required field sets.
-- Existing versions have no new requirements by default.
ALTER TABLE private.crm_field_definitions ADD COLUMN required_at_create boolean NOT NULL DEFAULT false;
ALTER TABLE private.crm_process_transitions ADD COLUMN required_field_keys text[] NOT NULL DEFAULT ARRAY[]::text[];
ALTER TABLE private.crm_process_transitions ADD CONSTRAINT crm_transition_required_field_keys_bound CHECK(cardinality(required_field_keys)<=100 AND array_position(required_field_keys,NULL) IS NULL);

CREATE FUNCTION private.crm_normalize_required_field_keys(p_keys jsonb)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF jsonb_typeof(p_keys) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid required field list' USING errcode='22023'; END IF;
 IF jsonb_array_length(p_keys)>100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_keys) x WHERE jsonb_typeof(x)<>'string' OR (x#>>'{}') !~ '^[a-z][a-z0-9_]{0,62}$')
 OR jsonb_array_length(p_keys)<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(p_keys) x)
 THEN RAISE EXCEPTION 'Invalid required field list' USING errcode='22023'; END IF;
 RETURN ARRAY(SELECT x FROM jsonb_array_elements_text(p_keys) x ORDER BY x);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_normalize_required_field_keys(jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Presence is a stored typed value. False and zero are valid; blank text
-- and JSON null are not. Required-at-create is an admission rule, not a
-- lifetime NOT NULL constraint. Transition checks use current values.
CREATE FUNCTION private.crm_required_fields_ready(p_request uuid,p_keys text[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT NOT EXISTS(SELECT 1 FROM unnest(p_keys) k WHERE NOT EXISTS(
  SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=p_request AND x.field_key=k))
$f$;
REVOKE ALL ON FUNCTION private.crm_required_fields_ready(uuid,text[]) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_initial_fields_apply(p_token text,p_request uuid,p_values jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE q private.crm_requests%ROWTYPE; role_id text; k text; val jsonb; f private.crm_field_definitions%ROWTYPE;
BEGIN
 SELECT * INTO STRICT q FROM private.crm_requests WHERE id=p_request;
 IF jsonb_typeof(p_values) IS DISTINCT FROM 'object' OR pg_column_size(p_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_values))>100 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_values<>'{}'::jsonb AND (
 NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',q.process_id,q.department_id,q.team_id)
 OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',q.process_id,q.department_id,q.team_id))
 THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=private.local_actor(p_token);
 FOR k,val IN SELECT key,value FROM jsonb_each(p_values) ORDER BY key LOOP
  SELECT d.* INTO f FROM private.crm_field_definitions d JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit
  WHERE d.version_id=q.version_id AND d.field_key=k;
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
  INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val);
 END LOOP;
 IF NOT private.crm_required_fields_ready(q.id,ARRAY(SELECT field_key FROM private.crm_field_definitions WHERE version_id=q.version_id AND required_at_create))
 THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_initial_fields_apply(text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Prospective field projection, without creating any temporary request.
CREATE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR NOT EXISTS(SELECT 1 FROM private.crm_field_role_access a WHERE a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit))) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key AND a.role_slug=role_id AND a.can_edit
 WHERE d.version_id=v_version AND v_can_edit;
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',items);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_field_options(text,uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_field_options(text,uuid,uuid,uuid) TO service_role;
CREATE OR REPLACE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'required_at_create',f.required_at_create,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_snapshot(uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles','required_at_create'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR (f ? 'required_at_create' AND jsonb_typeof(f->'required_at_create') IS DISTINCT FROM 'boolean')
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
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options,required_at_create) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options',coalesce((f->>'required_at_create')::boolean,false));
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  pos:=pos+1;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_config_replace(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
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
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'allowed_roles',coalesce((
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys'])<>'{}'::jsonb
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
  IF v_e ? 'required_field_keys' THEN PERFORM private.crm_normalize_required_field_keys(v_e->'required_field_keys'); END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(SELECT 1 FROM private.crm_field_role_access a WHERE a.version_id=d.version_id AND a.field_key=d.field_key AND a.can_edit))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb) TO service_role;


CREATE FUNCTION private.crm_request_create_fields(p_token text, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[],p_expected_version uuid,p_initial_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_version uuid; v_stage uuid; v_request private.crm_requests%ROWTYPE; v_employee uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid request fields' USING errcode='22023';
 END IF;
 SELECT id INTO v_version FROM private.crm_process_versions
 WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF p_expected_version IS NOT NULL AND p_expected_version IS DISTINCT FROM v_version THEN RAISE EXCEPTION 'Process version changed' USING errcode='40001'; END IF;
 SELECT id INTO v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 IF v_stage IS NULL OR NOT private.crm_validate_process_graph(v_version)
 THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 INSERT INTO private.crm_requests(title,description,created_by,process_id,version_id,stage_id,department_id,team_id)
 VALUES(btrim(p_title),p_description,v_actor,p_process,v_version,v_stage,p_department,p_team)
 RETURNING * INTO v_request;
 -- On creation there are no existing participants; this explicit command
 -- requires scoped view/assign before creating participant relationships.
 IF cardinality(p_employees)>0 AND (NOT private.crm_has_request_permission(p_token,'tasks.view_details',v_request.id)
 OR NOT private.crm_has_request_permission(p_token,'tasks.assign',v_request.id)) THEN RAISE EXCEPTION 'Initial assignment denied' USING errcode='42501'; END IF;
 FOREACH v_employee IN ARRAY p_employees LOOP
  IF v_employee=v_actor OR NOT private.crm_participant_eligible(v_request.id,v_employee) THEN RAISE EXCEPTION 'Initial participant not eligible' USING errcode='42501'; END IF;
  INSERT INTO private.crm_request_participants(request_id,user_id) VALUES(v_request.id,v_employee);
 END LOOP;
 PERFORM private.crm_validate_responsibles(p_token,v_request.id,v_stage,p_employees);
 PERFORM private.crm_replace_responsibles(v_request.id,p_employees);
 PERFORM private.crm_initial_fields_apply(p_token,v_request.id,p_initial_values);
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(v_request.id,v_actor,0,'request.created',CASE WHEN cardinality(p_employees)=0 THEN '["title","description","stage_id"]'::jsonb ELSE jsonb_build_object('fields',jsonb_build_array('title','description','stage_id'),'to_responsible_ids',p_employees) END);
 PERFORM private.crm_wip_check_entry(p_token,v_request.id,NULL,p_wip_reason);
 RETURN jsonb_build_object('id',v_request.id,'number',v_request.number::text,'revision','0','stage_id',v_stage,'stage_responsible_ids',p_employees);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_fields(text,uuid,uuid,uuid,text,text,text,uuid[],uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION private.crm_request_create_once_fields(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[],p_expected_version uuid,p_initial_values jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_digest bytea; v_existing private.crm_request_creation_keys%ROWTYPE; v_result jsonb; v_ids uuid[]; v_payload jsonb;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_operation_id IS NULL OR p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid creation operation' USING errcode='22023';
 END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 IF p_wip_reason IS NOT NULL AND length(regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) NOT BETWEEN 1 AND 1000 THEN RAISE EXCEPTION 'Invalid capacity override reason' USING errcode='22023'; END IF;
 v_ids:=private.crm_normalize_responsibles(p_employees);
 v_payload:=(CASE WHEN p_wip_reason IS NULL THEN jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description)
 ELSE jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description,'wip_override',regexp_replace(p_wip_reason,'^[[:space:]]+|[[:space:]]+$','','g')) END);
 IF cardinality(v_ids)>0 THEN v_payload:=v_payload||jsonb_build_array('responsibles',to_jsonb(v_ids)); END IF;
 IF jsonb_typeof(p_initial_values) IS DISTINCT FROM 'object' OR pg_column_size(p_initial_values)>524288 THEN RAISE EXCEPTION 'Invalid initial fields' USING errcode='22023'; END IF;
 IF p_expected_version IS NOT NULL THEN v_payload:=v_payload||jsonb_build_array('field_version',p_expected_version,'initial_fields',p_initial_values); END IF;
 IF p_expected_version IS NULL AND p_initial_values<>'{}'::jsonb THEN RAISE EXCEPTION 'Field version required' USING errcode='22023'; END IF;
 v_digest:=extensions.digest(v_payload::text,'sha256');
 -- Unique constraint serializes identical actor/key submissions, including
 -- concurrent transactions. An exception rolls back both receipt and request.
 INSERT INTO private.crm_request_creation_keys(actor_id,operation_id,payload_digest)
 VALUES(v_actor,p_operation_id,v_digest) ON CONFLICT(actor_id,operation_id) DO NOTHING;
 SELECT * INTO STRICT v_existing FROM private.crm_request_creation_keys
 WHERE actor_id=v_actor AND operation_id=p_operation_id FOR UPDATE;
 IF v_existing.payload_digest IS DISTINCT FROM v_digest
 THEN RAISE EXCEPTION 'Creation operation payload mismatch' USING errcode='22023'; END IF;
 IF v_existing.receipt IS NOT NULL THEN
  IF cardinality(v_ids)>0 AND (NOT private.crm_has_request_permission(p_token,'tasks.view_details',v_existing.request_id) OR NOT private.crm_has_request_permission(p_token,'tasks.assign',v_existing.request_id)) THEN RAISE EXCEPTION 'Initial assignment replay denied' USING errcode='42501'; END IF;
  IF p_wip_reason IS NOT NULL AND NOT private.crm_has_request_permission(p_token,'requests.wip_override',v_existing.request_id) THEN RAISE EXCEPTION 'Capacity override denied' USING errcode='42501'; END IF;
  IF p_initial_values<>'{}'::jsonb AND (NOT private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
   OR NOT private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team)
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_initial_values) k WHERE NOT EXISTS(
    SELECT 1 FROM private.crm_requests q JOIN private.crm_field_role_access a ON a.version_id=q.version_id AND a.field_key=k AND a.can_edit JOIN public.profiles p ON p.role=a.role_slug AND p.id=v_actor WHERE q.id=v_existing.request_id)))
  THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,v_ids,p_expected_version,p_initial_values);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_create_once_fields(text,uuid,uuid,uuid,uuid,text,text,text,uuid[],uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;


CREATE OR REPLACE FUNCTION private.crm_request_create_many(p_token text,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text,p_employees uuid[])
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees,NULL,'{}'::jsonb) $f$;
CREATE OR REPLACE FUNCTION private.crm_request_create_once_many(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_wip_reason text,p_employees uuid[])
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$ SELECT private.crm_request_create_once_fields(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees,NULL,'{}'::jsonb) $f$;
CREATE FUNCTION public.local_crm_request_create_configured(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text,p_employees uuid[],p_wip_reason text,p_expected_version uuid,p_initial_values jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF p_expected_version IS NULL THEN RAISE EXCEPTION 'Field version required' USING errcode='22023'; END IF;
 RETURN private.crm_request_create_once_fields(p_token,p_operation_id,p_process,p_department,p_team,p_title,p_description,p_wip_reason,p_employees,p_expected_version,p_initial_values);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_configured(text,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_configured(text,uuid,uuid,uuid,uuid,text,text,uuid[],text,uuid,jsonb) TO service_role;
CREATE OR REPLACE FUNCTION private.crm_request_handoff_many(p_token text, p_request uuid, p_expected_revision bigint, p_to_stage uuid, p_confirmed boolean, p_wip_reason text, p_next_responsibles uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid; v_request private.crm_requests%ROWTYPE;
 v_edge private.crm_process_transitions%ROWTYPE; v_revision bigint; v_old uuid[]; v_new uuid[]; v_completion jsonb;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.crm_lock_mutation_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO v_request FROM private.crm_requests WHERE id=p_request FOR UPDATE;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'requests.transition',p_request)
 THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 IF p_expected_revision IS DISTINCT FROM v_request.revision THEN RAISE EXCEPTION 'Revision conflict' USING errcode='40001'; END IF;
 SELECT e.* INTO v_edge FROM private.crm_process_transitions e
 JOIN private.crm_process_versions v ON v.id=e.version_id
 JOIN private.crm_process_stages s ON s.id=e.from_stage_id AND s.version_id=e.version_id
 WHERE e.version_id=v_request.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal
 AND e.from_stage_id=v_request.stage_id AND e.to_stage_id=p_to_stage;
 IF NOT FOUND THEN RAISE EXCEPTION 'Transition unavailable' USING errcode='55000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.crm_transition_role_grants g JOIN public.profiles p ON p.role=g.role_slug
 WHERE p.id=v_actor AND g.version_id=v_edge.version_id AND g.from_stage_id=v_edge.from_stage_id AND g.to_stage_id=v_edge.to_stage_id)
 THEN RAISE EXCEPTION 'Transition access denied' USING errcode='42501'; END IF;
 IF v_edge.require_description AND btrim(v_request.description)='' THEN
  RAISE EXCEPTION 'Description required' USING errcode='22023';
 END IF;
 IF v_edge.require_participant AND NOT EXISTS(
 SELECT 1 FROM private.crm_request_participants x JOIN public.profiles p ON p.id=x.user_id
 JOIN public.app_roles r ON r.slug=p.role AND r.active
 JOIN public.app_users u ON u.id=p.id
 WHERE x.request_id=p_request AND p.active AND NOT u.locked_permanently
 AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN RAISE EXCEPTION 'Active participant required' USING errcode='22023'; END IF;
 IF v_edge.require_confirmation AND p_confirmed IS DISTINCT FROM true THEN
  RAISE EXCEPTION 'Confirmation required' USING errcode='22023';
 END IF;
 IF NOT private.crm_required_fields_ready(p_request,v_edge.required_field_keys) THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
 v_completion:=private.crm_completion_guard(p_request,p_to_stage,v_actor);
 v_old:=private.crm_responsible_ids(p_request);v_new:=private.crm_normalize_responsibles(p_next_responsibles);
 PERFORM private.crm_validate_responsibles(p_token,p_request,p_to_stage,v_new);
 PERFORM private.crm_replace_responsibles(p_request,v_new);
 UPDATE private.crm_requests SET stage_id=p_to_stage,revision=revision+1,updated_at=clock_timestamp()
 WHERE id=p_request RETURNING revision INTO v_revision;
 INSERT INTO private.crm_request_events(request_id,actor_id,revision,action,changed_fields)
 VALUES(p_request,v_actor,v_revision,'request.transitioned',jsonb_build_object(
 'from_stage_id',v_request.stage_id,'to_stage_id',p_to_stage,'confirmed',v_edge.require_confirmation,'from_responsible_ids',v_old,'to_responsible_ids',v_new,'completion_mode',v_completion->'mode','completion_confirmed',v_completion->'confirmed','completion_required',v_completion->'required'));
 PERFORM private.crm_wip_check_entry_many(p_token,p_request,v_request.stage_id,v_old,p_wip_reason);
 RETURN jsonb_build_object('id',p_request,'revision',v_revision::text,'stage_id',p_to_stage,'stage_responsible_ids',v_new);
END;
$function$;
REVOKE ALL ON FUNCTION private.crm_request_handoff_many(text,uuid,bigint,uuid,boolean,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role;

-- Show only missing fields already visible to this request viewer. Hidden
-- requirements still block the transition, but no hidden key, label or count
-- is returned.
CREATE FUNCTION private.crm_visible_missing_required_fields(p_request uuid,p_keys text[],p_actor uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label) ORDER BY d.position),'[]'::jsonb)
 FROM private.crm_requests q JOIN private.crm_field_definitions d ON d.version_id=q.version_id
 JOIN private.crm_field_role_access a ON a.version_id=d.version_id AND a.field_key=d.field_key
 JOIN public.profiles p ON p.role=a.role_slug AND p.id=p_actor
 WHERE q.id=p_request AND d.field_key=ANY(p_keys)
 AND NOT EXISTS(SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=q.id AND x.field_key=d.field_key)
$f$;
REVOKE ALL ON FUNCTION private.crm_visible_missing_required_fields(uuid,text[],uuid) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.local_crm_request_detail(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_result jsonb;
BEGIN
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT jsonb_build_object('id',q.id,'number',q.number::text,'title',q.title,'description',q.description,
 'priority',q.priority,'process_id',q.process_id,'process_name',p.name,'stage_id',q.stage_id,'stage_name',s.name,
 'version_id',q.version_id,'revision',q.revision::text,'terminal',s.is_terminal,
 'responsible_required',s.responsible_required,
 'stage_responsible_ids',private.crm_responsible_ids(q.id),
 'stage_responsibles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',z.user_id,'name',rp.full_name,'needs_review',NOT private.crm_participant_eligible(q.id,z.user_id)) ORDER BY rp.full_name,z.user_id) FROM private.crm_request_responsibles z JOIN public.profiles rp ON rp.id=z.user_id WHERE z.request_id=q.id),'[]'::jsonb),
 'can_view_wip_audit',private.crm_has_request_permission(p_token,'requests.wip_audit_view',q.id),
 'can_override_wip',private.crm_has_request_permission(p_token,'requests.wip_override',q.id),
 'can_assign_responsible',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.assign',q.id),
 'can_edit_description',v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'tasks.edit_description',q.id),
 'completion_options',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_completion_eligible(q.id,v_actor) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor)) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id AND e.completion_mode<>'none'),'[]'::jsonb) ELSE '[]'::jsonb END,
 'transitions',CASE WHEN v.published_at IS NOT NULL AND NOT s.is_terminal AND private.crm_has_request_permission(p_token,'requests.transition',q.id) THEN
 coalesce((SELECT jsonb_agg(jsonb_build_object('to_stage_id',e.to_stage_id,'name',dest.name,'terminal',dest.is_terminal,'responsible_required',dest.responsible_required,'require_confirmation',e.require_confirmation,'completion',private.crm_completion_status(q.id,e.to_stage_id,v_actor),
 'missing_required_fields',private.crm_visible_missing_required_fields(q.id,e.required_field_keys,v_actor),
 'blocked_reason',CASE WHEN e.require_description AND btrim(q.description)='' THEN 'description'
 WHEN e.require_participant AND NOT EXISTS(SELECT 1 FROM private.crm_request_participants x
 JOIN public.profiles ep ON ep.id=x.user_id AND ep.active JOIN public.app_roles er ON er.slug=ep.role AND er.active
 JOIN public.app_users u ON u.id=ep.id WHERE x.request_id=q.id AND NOT u.locked_permanently AND (u.locked_until IS NULL OR u.locked_until<=now()))
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
 FROM private.crm_process_transitions e JOIN private.crm_process_stages dest ON dest.id=e.to_stage_id AND dest.version_id=e.version_id
 JOIN private.crm_transition_role_grants g ON g.version_id=e.version_id AND g.from_stage_id=e.from_stage_id AND g.to_stage_id=e.to_stage_id
 JOIN public.profiles actor ON actor.id=v_actor AND actor.role=g.role_slug
 WHERE e.version_id=q.version_id AND e.from_stage_id=q.stage_id),'[]'::jsonb) ELSE '[]'::jsonb END)
 INTO v_result FROM private.crm_requests q JOIN private.e1_processes p ON p.id=q.process_id
 JOIN private.crm_process_versions v ON v.id=q.version_id
 JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
 WHERE q.id=p_request AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id);
 IF v_result IS NULL THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 RETURN v_result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_detail(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_detail(text,uuid) TO service_role;


