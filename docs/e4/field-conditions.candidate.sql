-- E4.5a: typed AND conditions per versioned transition. No executable expressions.
ALTER TABLE private.crm_process_transitions ADD COLUMN field_conditions jsonb NOT NULL DEFAULT '[]'::jsonb CHECK(jsonb_typeof(field_conditions)='array');

CREATE FUNCTION private.crm_condition_compare(p_kind text,p_left jsonb,p_right jsonb)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE l text:=p_left#>>'{}';r text:=p_right#>>'{}';
BEGIN
 IF p_kind IN ('integer','decimal') THEN
  RETURN CASE WHEN l::numeric<r::numeric THEN -1 WHEN l::numeric>r::numeric THEN 1 ELSE 0 END;
 ELSIF p_kind='date' THEN
  RETURN CASE WHEN l::date<r::date THEN -1 WHEN l::date>r::date THEN 1 ELSE 0 END;
 END IF;
 RETURN CASE WHEN p_left=p_right THEN 0 ELSE 1 END;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_condition_compare(text,jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_field_conditions(p_version uuid,p_conditions jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE c jsonb; d private.crm_field_definitions%ROWTYPE; op text; operand jsonb;
BEGIN
 IF jsonb_typeof(p_conditions) IS DISTINCT FROM 'array' OR jsonb_array_length(p_conditions)>50 OR pg_column_size(p_conditions)>65536
 THEN RAISE EXCEPTION 'Invalid field conditions' USING errcode='22023';END IF;
 FOR c IN SELECT value FROM jsonb_array_elements(p_conditions) LOOP
  IF jsonb_typeof(c) IS DISTINCT FROM 'object' OR (c-ARRAY['field_key','op','value','upper'])<>'{}'::jsonb
   OR jsonb_typeof(c->'field_key') IS DISTINCT FROM 'string' OR jsonb_typeof(c->'op') IS DISTINCT FROM 'string'
  THEN RAISE EXCEPTION 'Invalid field condition' USING errcode='22023';END IF;
  SELECT * INTO d FROM private.crm_field_definitions WHERE version_id=p_version AND field_key=c->>'field_key';
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown condition field' USING errcode='22023';END IF;
  op:=c->>'op';
  IF op IN ('present','absent') THEN
   IF c ? 'value' OR c ? 'upper' THEN RAISE EXCEPTION 'Unexpected condition operand' USING errcode='22023';END IF;
   CONTINUE;
  END IF;
  IF op NOT IN ('eq','neq','gt','gte','lt','lte','between','contains','in')
   OR (op IN ('gt','gte','lt','lte','between') AND d.kind NOT IN ('integer','decimal','date'))
   OR (op='contains' AND d.kind NOT IN ('text','multiline'))
   OR (op='in' AND d.kind<>'select')
   OR (op='neq' AND d.kind='boolean')
   OR (op<>'between' AND c ? 'upper')
  THEN RAISE EXCEPTION 'Invalid operator for field type' USING errcode='22023';END IF;
  IF op='in' THEN
   IF jsonb_typeof(c->'value') IS DISTINCT FROM 'array' OR jsonb_array_length(c->'value') NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid condition list' USING errcode='22023';END IF;
   FOR operand IN SELECT value FROM jsonb_array_elements(c->'value') LOOP
    IF NOT private.crm_field_value_valid(d.kind,d.options,operand) THEN RAISE EXCEPTION 'Invalid condition operand' USING errcode='22023';END IF;
   END LOOP;
   IF jsonb_array_length(c->'value')<>(SELECT count(DISTINCT value) FROM jsonb_array_elements(c->'value')) THEN RAISE EXCEPTION 'Duplicate condition operand' USING errcode='22023';END IF;
  ELSE
   IF NOT private.crm_field_value_valid(d.kind,d.options,c->'value') THEN RAISE EXCEPTION 'Invalid condition operand' USING errcode='22023';END IF;
   IF op='between' THEN
    IF NOT private.crm_field_value_valid(d.kind,d.options,c->'upper') OR private.crm_condition_compare(d.kind,c->'value',c->'upper')>0 THEN RAISE EXCEPTION 'Invalid condition range' USING errcode='22023';END IF;
   END IF;
  END IF;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_field_conditions(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_field_conditions_ready(p_request uuid,p_conditions jsonb)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE c jsonb; d private.crm_field_definitions%ROWTYPE; actual jsonb; op text; cmp integer; version uuid;
BEGIN
 SELECT version_id INTO version FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND THEN RETURN false;END IF;
 FOR c IN SELECT value FROM jsonb_array_elements(p_conditions) LOOP
  SELECT * INTO d FROM private.crm_field_definitions WHERE version_id=version AND field_key=c->>'field_key';
  IF NOT FOUND THEN RETURN false;END IF;
  SELECT value INTO actual FROM private.crm_request_field_values WHERE request_id=p_request AND version_id=version AND field_key=d.field_key;
  op:=c->>'op';
  IF op='absent' THEN IF actual IS NOT NULL THEN RETURN false;END IF;CONTINUE;END IF;
  IF actual IS NULL THEN RETURN false;END IF;
  IF op='present' THEN CONTINUE;END IF;
  IF op='contains' THEN
   IF strpos(actual#>>'{}',c->'value'#>>'{}')=0 THEN RETURN false;END IF;
  ELSIF op='in' THEN
   IF NOT ((c->'value') @> jsonb_build_array(actual)) THEN RETURN false;END IF;
  ELSE
   cmp:=private.crm_condition_compare(d.kind,actual,c->'value');
   IF NOT coalesce(CASE op WHEN 'eq' THEN cmp=0 WHEN 'neq' THEN cmp<>0 WHEN 'gt' THEN cmp>0 WHEN 'gte' THEN cmp>=0 WHEN 'lt' THEN cmp<0 WHEN 'lte' THEN cmp<=0 WHEN 'between' THEN cmp>=0 AND private.crm_condition_compare(d.kind,actual,c->'upper')<=0 ELSE false END,false) THEN RETURN false;END IF;
  END IF;
 END LOOP;
 RETURN true;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_field_conditions_ready(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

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
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'field_conditions',e.field_conditions,'allowed_roles',coalesce((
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
   OR (v_e-ARRAY['from_stage_id','to_stage_id','require_description','require_participant','require_confirmation','allowed_roles','completion_mode','completion_count','required_field_keys','field_conditions'])<>'{}'::jsonb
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
   require_description,require_participant,require_confirmation,completion_mode,completion_count,required_field_keys,field_conditions)
  VALUES(v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,
   (v_e->>'require_description')::boolean,(v_e->>'require_participant')::boolean,
   (v_e->>'require_confirmation')::boolean,coalesce(v_e->>'completion_mode','none'),(v_e->>'completion_count')::integer,private.crm_normalize_required_field_keys(coalesce(v_e->'required_field_keys','[]'::jsonb)),
   coalesce(v_e->'field_conditions',(SELECT old_edge->'field_conditions' FROM jsonb_array_elements(coalesce(v_old->'transitions','[]'::jsonb)) old_edge WHERE old_edge->>'from_stage_id'=v_e->>'from_stage_id' AND old_edge->>'to_stage_id'=v_e->>'to_stage_id'),'[]'::jsonb));
  INSERT INTO private.crm_transition_role_grants(version_id,from_stage_id,to_stage_id,role_slug)
   SELECT DISTINCT v_version,(v_e->>'from_stage_id')::uuid,(v_e->>'to_stage_id')::uuid,x.value
   FROM jsonb_array_elements_text(v_e->'allowed_roles') x;
 END LOOP;
 IF p_graph ? 'fields' THEN PERFORM private.crm_field_config_replace(v_version,p_graph->'fields'); END IF;
 PERFORM private.crm_validate_field_conditions(v_version,t.field_conditions) FROM private.crm_process_transitions t WHERE t.version_id=v_version;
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
 IF NOT private.crm_field_conditions_ready(p_request,v_edge.field_conditions) THEN RAISE EXCEPTION 'Field conditions not satisfied' USING errcode='P0001',DETAIL='CRM_REQUIRED_FIELDS'; END IF;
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
 THEN 'participant' WHEN NOT private.crm_required_fields_ready(q.id,e.required_field_keys) OR NOT private.crm_field_conditions_ready(q.id,e.field_conditions) THEN 'fields' WHEN (private.crm_completion_status(q.id,e.to_stage_id,v_actor)->>'ready') IS DISTINCT FROM 'true' THEN 'completion' ELSE null END) ORDER BY dest.position)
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
