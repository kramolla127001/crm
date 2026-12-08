-- E6.3a: immutable version-pinned policy for historical time and SLA.
-- Empty object: calendar time, no classified outcomes, no cycle/SLA targets.
ALTER TABLE private.crm_process_versions ADD COLUMN analytics_policy jsonb NOT NULL DEFAULT '{}' CHECK(jsonb_typeof(analytics_policy)='object');

CREATE FUNCTION private.crm_validate_work_intervals(p_intervals jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE x jsonb; a int; b int; last_end int:=0;
BEGIN
 IF jsonb_typeof(p_intervals) IS DISTINCT FROM 'array' OR jsonb_array_length(p_intervals)>8 THEN RAISE EXCEPTION 'Invalid work intervals' USING errcode='22023';END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(p_intervals) LOOP
  IF jsonb_typeof(x) IS DISTINCT FROM 'array' OR jsonb_array_length(x)<>2 THEN RAISE EXCEPTION 'Invalid interval pair' USING errcode='22023';END IF;
  IF jsonb_typeof(x->0) IS DISTINCT FROM 'number' OR jsonb_typeof(x->1) IS DISTINCT FROM 'number' OR (x->>0)!~'^[0-9]{1,4}$' OR (x->>1)!~'^[0-9]{1,4}$' THEN RAISE EXCEPTION 'Invalid interval minute' USING errcode='22023';END IF;
  a:=(x->>0)::int;b:=(x->>1)::int;
  IF a<last_end OR b<=a OR b>1440 THEN RAISE EXCEPTION 'Overlapping or invalid work interval' USING errcode='22023';END IF;
  last_end:=b;
 END LOOP;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_work_intervals(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_analytics_policy(p_version uuid,p_policy jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE k text; v jsonb; cal jsonb; d date;
BEGIN
 IF jsonb_typeof(p_policy) IS DISTINCT FROM 'object' OR pg_column_size(p_policy)>65536 OR (p_policy-ARRAY['time_mode','calendar','cycle_start_stage_id','outcomes','process_sla_minutes','stage_sla_minutes'])<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid analytics policy' USING errcode='22023';END IF;
 IF p_policy?'time_mode' AND (jsonb_typeof(p_policy->'time_mode') IS DISTINCT FROM 'string' OR p_policy->>'time_mode' NOT IN ('calendar','working')) THEN RAISE EXCEPTION 'Invalid time mode' USING errcode='22023';END IF;
 cal:=p_policy->'calendar';
 IF coalesce(p_policy->>'time_mode','calendar')='working' AND cal IS NULL THEN RAISE EXCEPTION 'Working calendar required' USING errcode='22023';END IF;
 IF cal IS NOT NULL THEN
  IF jsonb_typeof(cal) IS DISTINCT FROM 'object' OR NOT(cal ?& ARRAY['timezone','week','exceptions']) OR (cal-ARRAY['timezone','week','exceptions'])<>'{}'::jsonb OR jsonb_typeof(cal->'timezone') IS DISTINCT FROM 'string' OR length(cal->>'timezone')>100 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=cal->>'timezone') OR cal->>'timezone' LIKE 'posix/%' OR cal->>'timezone' LIKE 'right/%' THEN RAISE EXCEPTION 'Invalid calendar' USING errcode='22023';END IF;
  IF jsonb_typeof(cal->'week') IS DISTINCT FROM 'object' OR jsonb_typeof(cal->'exceptions') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid calendar days' USING errcode='22023';END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(cal->'exceptions'))>366 THEN RAISE EXCEPTION 'Too many calendar exceptions' USING errcode='22023';END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(cal->'week') LOOP
   IF k NOT IN ('1','2','3','4','5','6','7') THEN RAISE EXCEPTION 'Invalid weekday' USING errcode='22023';END IF;
   PERFORM private.crm_validate_work_intervals(v);
  END LOOP;
  FOR k,v IN SELECT key,value FROM jsonb_each(cal->'exceptions') LOOP
   IF k!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'Invalid exception date' USING errcode='22023';END IF;
   BEGIN d:=k::date; EXCEPTION WHEN datetime_field_overflow OR invalid_datetime_format THEN RAISE EXCEPTION 'Invalid exception date' USING errcode='22023';END;
   IF to_char(d,'YYYY-MM-DD')<>k OR d<date '2000-01-01' OR d>date '2100-12-31' THEN RAISE EXCEPTION 'Invalid exception date' USING errcode='22023';END IF;
   PERFORM private.crm_validate_work_intervals(v);
  END LOOP;
 END IF;
 IF p_policy?'cycle_start_stage_id' AND p_policy->'cycle_start_stage_id'<>'null'::jsonb AND (jsonb_typeof(p_policy->'cycle_start_stage_id') IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=p_policy->>'cycle_start_stage_id' AND NOT s.is_terminal)) THEN RAISE EXCEPTION 'Invalid cycle start stage' USING errcode='22023';END IF;
 IF p_policy?'process_sla_minutes' AND p_policy->'process_sla_minutes'<>'null'::jsonb THEN
  v:=p_policy->'process_sla_minutes';
  IF jsonb_typeof(v) IS DISTINCT FROM 'number' OR v::text!~'^[1-9][0-9]{0,6}$' THEN RAISE EXCEPTION 'Invalid process SLA' USING errcode='22023';END IF;
  IF v::text::int>5256000 THEN RAISE EXCEPTION 'Process SLA limit' USING errcode='22023';END IF;
 END IF;
 IF p_policy?'outcomes' THEN
  IF jsonb_typeof(p_policy->'outcomes') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid outcomes' USING errcode='22023';END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(p_policy->'outcomes') LOOP
   IF jsonb_typeof(v) IS DISTINCT FROM 'string' OR v#>>'{}' NOT IN ('success','failure','cancelled','other') OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=k AND s.is_terminal) THEN RAISE EXCEPTION 'Invalid terminal outcome' USING errcode='22023';END IF;
  END LOOP;
 END IF;
 IF p_policy?'stage_sla_minutes' THEN
  IF jsonb_typeof(p_policy->'stage_sla_minutes') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid stage SLA' USING errcode='22023';END IF;
  FOR k,v IN SELECT key,value FROM jsonb_each(p_policy->'stage_sla_minutes') LOOP
   IF jsonb_typeof(v) IS DISTINCT FROM 'number' OR v::text!~'^[1-9][0-9]{0,6}$' OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=k AND NOT s.is_terminal) THEN RAISE EXCEPTION 'Invalid stage SLA' USING errcode='22023';END IF;
   IF v::text::int>5256000 THEN RAISE EXCEPTION 'Stage SLA limit' USING errcode='22023';END IF;
  END LOOP;
 END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_analytics_policy(uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Input policy is already validated and stored on the immutable version.
-- Work intervals are local wall-clock boundaries, elapsed overlap in seconds.
-- Date exceptions replace the corresponding weekday; missing day = closed.
CREATE FUNCTION private.crm_policy_seconds(p_policy jsonb,p_start timestamptz,p_end timestamptz)
RETURNS numeric LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE zone text; cal jsonb; first_day date; last_day date; seconds numeric;
BEGIN
 IF p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end) OR p_end<p_start THEN RETURN NULL;END IF;
 IF coalesce(p_policy->>'time_mode','calendar')='calendar' THEN RETURN extract(epoch FROM p_end-p_start);END IF;
 cal:=p_policy->'calendar';zone:=cal->>'timezone';
 first_day:=(p_start AT TIME ZONE zone)::date;last_day:=(p_end AT TIME ZONE zone)::date;
 IF last_day-first_day>3660 THEN RETURN NULL;END IF;
 WITH days AS (SELECT first_day+i AS day FROM generate_series(0,last_day-first_day) i),
 windows AS (
  SELECT greatest(p_start,(d.day::timestamp+make_interval(mins=>(x->>0)::int)) AT TIME ZONE zone) AS a,
   least(p_end,(d.day::timestamp+make_interval(mins=>(x->>1)::int)) AT TIME ZONE zone) AS b
  FROM days d CROSS JOIN LATERAL jsonb_array_elements(coalesce(cal->'exceptions'->to_char(d.day,'YYYY-MM-DD'),cal->'week'->extract(isodow FROM d.day)::int::text,'[]'::jsonb)) x
 ), merged AS (
  SELECT range_agg(tstzrange(a,b,'[)')) AS r FROM windows WHERE b>a
 )
 SELECT coalesce(sum(extract(epoch FROM upper(u.segment)-lower(u.segment))),0) INTO seconds FROM merged CROSS JOIN LATERAL unnest(merged.r) AS u(segment);
 RETURN seconds;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_policy_seconds(jsonb,timestamptz,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION private.crm_graph_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT jsonb_build_object(
  'process_id',v.process_id,'version_id',v.id,'version_no',v.version_no,
  'name',p.name,'published',v.published_at IS NOT NULL,
  'graph_valid',private.crm_validate_process_graph(v.id),
  'fields',private.crm_field_config_snapshot(v.id),'form_layout',v.form_layout,'analytics_policy',v.analytics_policy,
  'stages',coalesce((
   SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'is_initial',s.is_initial,
     'is_terminal',s.is_terminal,'responsible_required',s.responsible_required) ORDER BY s.position)
   FROM private.crm_process_stages s WHERE s.version_id=v.id),'[]'::jsonb),
  'transitions',coalesce((
   SELECT jsonb_agg(jsonb_build_object(
    'from_stage_id',e.from_stage_id,'to_stage_id',e.to_stage_id,
    'require_description',e.require_description,'require_participant',e.require_participant,
    'require_confirmation',e.require_confirmation,'completion_mode',e.completion_mode,'completion_count',e.completion_count,'required_field_keys',to_jsonb(e.required_field_keys),'field_conditions',e.field_conditions,'field_condition_groups',e.field_condition_groups,'allowed_roles',coalesce((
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
 IF EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND NOT EXISTS(
  SELECT 1 FROM private.crm_process_stages s CROSS JOIN public.app_roles ar WHERE s.version_id=d.version_id AND s.is_initial AND ar.active AND NOT ar.is_system AND private.crm_effective_field_access(d.version_id,s.id,d.field_key,ar.slug)='edit'))
 THEN RAISE EXCEPTION 'Required creation field has no editable role' USING errcode='22023'; END IF;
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
$f$;

-- Revalidate on publication in addition to draft save. The existing immutable
-- published-definition trigger protects the new column along with the graph.
CREATE OR REPLACE FUNCTION private.crm_guard_graph_publication()
RETURNS trigger LANGUAGE plpgsql SET search_path=''
AS $f$
BEGIN
 IF TG_OP='INSERT' THEN
  IF NEW.published_at IS NOT NULL THEN RAISE EXCEPTION 'Create draft before publication' USING errcode='55000';END IF;
 ELSIF OLD.published_at IS NULL AND NEW.published_at IS NOT NULL THEN
  IF NOT private.crm_validate_process_graph(NEW.id) THEN RAISE EXCEPTION 'Invalid process graph' USING errcode='22023';END IF;
  PERFORM private.crm_validate_analytics_policy(NEW.id,NEW.analytics_policy);
 END IF;
 RETURN NEW;
END;
$f$;
