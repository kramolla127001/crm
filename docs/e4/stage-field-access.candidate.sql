-- E4.3: owner-approved stage overrides; absence inherits base role access.
-- Candidate only. No seeds, grants or persistent cloud rollout.
CREATE TABLE private.crm_field_stage_access (
 version_id uuid NOT NULL,field_key text NOT NULL,stage_id uuid NOT NULL,
 role_slug text NOT NULL REFERENCES public.app_roles(slug),
 access_mode text NOT NULL CHECK(access_mode IN ('hidden','read','edit')),
 PRIMARY KEY(version_id,field_key,stage_id,role_slug),
 FOREIGN KEY(version_id,field_key) REFERENCES private.crm_field_definitions(version_id,field_key) ON DELETE CASCADE,
 FOREIGN KEY(version_id,stage_id) REFERENCES private.crm_process_stages(version_id,id) DEFERRABLE INITIALLY DEFERRED
);
ALTER TABLE private.crm_field_stage_access ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_field_stage_access FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER crm_field_stage_immutable BEFORE INSERT OR UPDATE OR DELETE ON private.crm_field_stage_access FOR EACH ROW EXECUTE FUNCTION private.crm_guard_published_definition();

CREATE FUNCTION private.crm_effective_field_access(p_version uuid,p_stage uuid,p_key text,p_role text)
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(
  (SELECT a.access_mode FROM private.crm_field_stage_access a WHERE a.version_id=p_version AND a.stage_id=p_stage AND a.field_key=p_key AND a.role_slug=p_role),
  (SELECT CASE WHEN a.can_edit THEN 'edit' ELSE 'read' END FROM private.crm_field_role_access a WHERE a.version_id=p_version AND a.field_key=p_key AND a.role_slug=p_role),
  'hidden')
$f$;
REVOKE ALL ON FUNCTION private.crm_effective_field_access(uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'required_at_create',f.required_at_create,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'stage_access',coalesce((SELECT jsonb_agg(jsonb_build_object('stage_id',a.stage_id,'role_slug',a.role_slug,'mode',a.access_mode) ORDER BY a.stage_id,a.role_slug) FROM private.crm_field_stage_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;

CREATE OR REPLACE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; a jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles','required_at_create','stage_access'])<>'{}'::jsonb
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
  IF f ? 'stage_access' THEN
   IF jsonb_typeof(f->'stage_access') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   IF jsonb_array_length(f->'stage_access')>8192 OR jsonb_array_length(f->'stage_access')<>(SELECT count(DISTINCT (x->>'stage_id',x->>'role_slug')) FROM jsonb_array_elements(f->'stage_access') x) THEN RAISE EXCEPTION 'Duplicate or excessive stage field access' USING errcode='22023'; END IF;
   FOR a IN SELECT value FROM jsonb_array_elements(f->'stage_access') LOOP
    IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR (a-ARRAY['stage_id','role_slug','mode'])<>'{}'::jsonb
      OR jsonb_typeof(a->'stage_id') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'role_slug') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('hidden','read','edit')
      OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=a->>'stage_id')
      OR NOT EXISTS(SELECT 1 FROM public.app_roles ar WHERE ar.slug=a->>'role_slug' AND ar.active AND NOT ar.is_system)
    THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   END LOOP;
  END IF;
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
  INSERT INTO private.crm_field_stage_access(version_id,field_key,stage_id,role_slug,access_mode)
  SELECT p_version,v_key,(x->>'stage_id')::uuid,x->>'role_slug',x->>'mode' FROM jsonb_array_elements(coalesce(f->'stage_access','[]'::jsonb)) x;
  pos:=pos+1;
 END LOOP;
END;
$f$;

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
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'value',x.value,'editable',editable AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',items);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields_set(p_token text,p_request uuid,p_expected_revision bigint,p_patch jsonb)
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
  SELECT d.* INTO f FROM private.crm_field_definitions d WHERE d.version_id=q.version_id AND d.field_key=k AND private.crm_effective_field_access(d.version_id,q.stage_id,d.field_key,role_id)='edit';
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

CREATE OR REPLACE FUNCTION private.crm_initial_fields_apply(p_token text,p_request uuid,p_values jsonb)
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
  SELECT d.* INTO f FROM private.crm_field_definitions d WHERE d.version_id=q.version_id AND d.field_key=k AND private.crm_effective_field_access(d.version_id,q.stage_id,d.field_key,role_id)='edit';
  IF NOT FOUND THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  IF NOT private.crm_field_value_valid(f.kind,f.options,val) THEN RAISE EXCEPTION 'Invalid custom field value' USING errcode='22023'; END IF;
  INSERT INTO private.crm_request_field_values(request_id,version_id,field_key,value) VALUES(q.id,q.version_id,k,val);
 END LOOP;
 IF NOT private.crm_required_fields_ready(q.id,ARRAY(SELECT field_key FROM private.crm_field_definitions WHERE version_id=q.version_id AND required_at_create))
 THEN RAISE EXCEPTION 'Required fields missing' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',items);
END;
$f$;

CREATE OR REPLACE FUNCTION private.crm_request_create_once_fields(p_token text, p_operation_id uuid, p_process uuid, p_department uuid, p_team uuid, p_title text, p_description text, p_wip_reason text,p_employees uuid[],p_expected_version uuid,p_initial_values jsonb)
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
    SELECT 1 FROM private.crm_requests q JOIN private.crm_process_stages s ON s.version_id=q.version_id AND s.is_initial JOIN public.profiles p ON p.id=v_actor WHERE q.id=v_existing.request_id AND private.crm_effective_field_access(q.version_id,s.id,k,p.role)='edit')))
  THEN RAISE EXCEPTION 'Field access denied' USING errcode='42501'; END IF;
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=private.crm_request_create_fields(p_token,p_process,p_department,p_team,p_title,p_description,p_wip_reason,v_ids,p_expected_version,p_initial_values);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_visible_missing_required_fields(p_request uuid,p_keys text[],p_actor uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label) ORDER BY d.position),'[]'::jsonb)
 FROM private.crm_requests q JOIN private.crm_field_definitions d ON d.version_id=q.version_id
 JOIN public.profiles p ON p.id=p_actor
 WHERE q.id=p_request AND d.field_key=ANY(p_keys) AND private.crm_effective_field_access(q.version_id,q.stage_id,d.field_key,p.role)<>'hidden'
 AND NOT EXISTS(SELECT 1 FROM private.crm_request_field_values x WHERE x.request_id=q.id AND x.field_key=d.field_key)
$f$;
