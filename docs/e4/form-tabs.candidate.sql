-- E4.4b explicit versioned form layouts. No new authorization or field suppression.
ALTER TABLE private.crm_process_versions ADD COLUMN form_layout jsonb NOT NULL DEFAULT '{}'::jsonb CHECK(jsonb_typeof(form_layout)='object');

CREATE FUNCTION private.crm_validate_form_layout(p_version uuid,p_layout jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE context text; tabs jsonb; t jsonb; s jsonb; k jsonb; tab_ids text[]; section_ids text[]; field_keys text[];
BEGIN
 IF jsonb_typeof(p_layout) IS DISTINCT FROM 'object' OR (p_layout-ARRAY['detail','create'])<>'{}'::jsonb OR pg_column_size(p_layout)>131072
 THEN RAISE EXCEPTION 'Invalid form layout' USING errcode='22023'; END IF;
 FOR context,tabs IN SELECT key,value FROM jsonb_each(p_layout) LOOP
  IF jsonb_typeof(tabs) IS DISTINCT FROM 'array' OR jsonb_array_length(tabs)>20 THEN RAISE EXCEPTION 'Invalid form tabs' USING errcode='22023';END IF;
  tab_ids:=ARRAY[]::text[];section_ids:=ARRAY[]::text[];field_keys:=ARRAY[]::text[];
  FOR t IN SELECT value FROM jsonb_array_elements(tabs) LOOP
   IF jsonb_typeof(t) IS DISTINCT FROM 'object' OR (t-ARRAY['id','label','sections'])<>'{}'::jsonb
    OR jsonb_typeof(t->'id') IS DISTINCT FROM 'string' OR t->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(t->'label') IS DISTINCT FROM 'string' OR length(btrim(t->>'label')) NOT BETWEEN 1 AND 120
    OR jsonb_typeof(t->'sections') IS DISTINCT FROM 'array' OR t->>'id'=ANY(tab_ids)
   THEN RAISE EXCEPTION 'Invalid form tab' USING errcode='22023'; END IF;
   tab_ids:=array_append(tab_ids,t->>'id');
   IF jsonb_array_length(t->'sections')>50 THEN RAISE EXCEPTION 'Too many form sections' USING errcode='22023';END IF;
   FOR s IN SELECT value FROM jsonb_array_elements(t->'sections') LOOP
    IF jsonb_typeof(s) IS DISTINCT FROM 'object' OR (s-ARRAY['id','label','field_keys'])<>'{}'::jsonb
     OR jsonb_typeof(s->'id') IS DISTINCT FROM 'string' OR s->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
     OR jsonb_typeof(s->'label') IS DISTINCT FROM 'string' OR length(btrim(s->>'label')) NOT BETWEEN 1 AND 120
     OR jsonb_typeof(s->'field_keys') IS DISTINCT FROM 'array' OR s->>'id'=ANY(section_ids)
    THEN RAISE EXCEPTION 'Invalid form section' USING errcode='22023'; END IF;
    section_ids:=array_append(section_ids,s->>'id');
    IF cardinality(section_ids)>50 OR jsonb_array_length(s->'field_keys')>100 THEN RAISE EXCEPTION 'Too many form sections or fields' USING errcode='22023';END IF;
    FOR k IN SELECT value FROM jsonb_array_elements(s->'field_keys') LOOP
     IF jsonb_typeof(k) IS DISTINCT FROM 'string' OR (k#>>'{}')=ANY(field_keys)
      OR NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=p_version AND d.field_key=k#>>'{}')
     THEN RAISE EXCEPTION 'Unknown or duplicate form field' USING errcode='22023';END IF;
     field_keys:=array_append(field_keys,k#>>'{}');
    END LOOP;
   END LOOP;
  END LOOP;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_form_layout(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Apply presentation only to the already-authorized field projection. Never read field values here.
CREATE FUNCTION private.crm_apply_form_layout(p_layout jsonb,p_context text,p_items jsonb)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE t jsonb; s jsonb; k text; item jsonb; result jsonb:='[]'::jsonb; assigned text[]:=ARRAY[]::text[];
BEGIN
 IF NOT (p_layout ? p_context) THEN RETURN p_items; END IF;
 FOR t IN SELECT value FROM jsonb_array_elements(p_layout->p_context) LOOP
  FOR s IN SELECT value FROM jsonb_array_elements(t->'sections') LOOP
   FOR k IN SELECT value FROM jsonb_array_elements_text(s->'field_keys') LOOP
    SELECT x INTO item FROM jsonb_array_elements(p_items) x WHERE x->>'key'=k;
    IF FOUND THEN
     result:=result||jsonb_build_array(item||jsonb_build_object('tab_id',t->>'id','tab_label',btrim(t->>'label'),'section_id',s->>'id','section',btrim(s->>'label')));
     assigned:=array_append(assigned,k);
    END IF;
   END LOOP;
  END LOOP;
 END LOOP;
 -- Unassigned fields remain reachable; presentation cannot suppress required fields.
 FOR item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
  IF NOT ((item->>'key')=ANY(assigned)) THEN
   result:=result||jsonb_build_array(item||jsonb_build_object('section',''));
  END IF;
 END LOOP;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_apply_form_layout(jsonb,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),'form_layout',v.form_layout,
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
 OR (p_graph-ARRAY['stages','transitions','fields','form_layout'])<>'{}'::jsonb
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
 IF p_graph ? 'form_layout' THEN
  PERFORM private.crm_validate_form_layout(v_version,p_graph->'form_layout');
  UPDATE private.crm_process_versions SET form_layout=p_graph->'form_layout' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_form_layout(v_version,(SELECT form_layout FROM private.crm_process_versions WHERE id=v_version));
 END IF;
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'help_text',f.help_text,'section',f.detail_section,'value',x.value,'editable',editable AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=q.version_id),'detail',items));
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'help_text',d.help_text,'section',coalesce(d.create_section,d.detail_section),'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY coalesce(d.create_position,d.position),d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',private.crm_apply_form_layout((SELECT form_layout FROM private.crm_process_versions WHERE id=v_version),'create',items));
END;
$f$;
