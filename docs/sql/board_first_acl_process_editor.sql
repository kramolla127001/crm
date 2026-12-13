-- Remove the obsolete requirement for an editable legacy role at draft save.
CREATE OR REPLACE FUNCTION public.local_crm_process_draft_save(p_token text, p_expected_revision bigint, p_process uuid, p_version uuid, p_name text, p_graph jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 OR (p_graph-ARRAY['stages','transitions','fields','form_layout','analytics_policy'])<>'{}'::jsonb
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys','field_conditions','field_condition_groups'])<>'{}'::jsonb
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
  IF v_e ? 'field_condition_groups' AND jsonb_typeof(v_e->'field_condition_groups') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid condition groups' USING errcode='22023'; END IF;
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys,field_conditions,field_condition_groups)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)),
   coalesce(v_e->'field_conditions',(SELECT old_edge->'field_conditions' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb),
   coalesce(v_e->'field_condition_groups',(SELECT old_edge->'field_condition_groups' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 PERFORM private.crm_validate_field_condition_groups(v_version,t.field_conditions,t.field_condition_groups) FROM private.crm_process_transitions t WHERE t.version_id=v_version;
 IF EXISTS(SELECT 1 FROM private.crm_process_transitions t CROSS JOIN LATERAL unnest(t.required_field_keys) k WHERE t.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.field_key=k))
 THEN RAISE EXCEPTION 'Unknown required field' USING errcode='22023'; END IF;
 IF EXISTS(SELECT 1 FROM private.crm_field_stage_access a WHERE a.version_id=v_version AND NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=a.version_id AND s.id=a.stage_id)) THEN RAISE EXCEPTION 'Unknown field access stage' USING errcode='22023'; END IF;
 -- Field access is configured on the published board, not in the draft graph.
 -- Required values and write permissions are still enforced at request creation.
 IF p_graph ? 'form_layout' THEN
  PERFORM private.crm_validate_form_layout(v_version,p_graph->'form_layout');
  UPDATE private.crm_process_versions SET form_layout=p_graph->'form_layout' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_form_layout(v_version,(SELECT form_layout FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 IF p_graph ? 'analytics_policy' THEN
  PERFORM private.crm_validate_analytics_policy(v_version,p_graph->'analytics_policy');
  UPDATE private.crm_process_versions SET analytics_policy=p_graph->'analytics_policy' WHERE id=v_version;
 ELSE
  PERFORM private.crm_validate_analytics_policy(v_version,(SELECT analytics_policy FROM private.crm_process_versions WHERE id=v_version));
 END IF;
 v_new:=private.crm_graph_snapshot(v_version);
 v_revision:=private.e1_admin_record(v_actor,'process.draft.save',v_version::text,v_old,v_new);
 RETURN v_new||jsonb_build_object('configuration_revision',v_revision::text);
END;
$function$;
