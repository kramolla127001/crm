-- E6.4a: personal report definitions, never persisted report data or access grants.
CREATE TABLE private.crm_analytics_reports (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 owner_id uuid NOT NULL REFERENCES public.profiles(id),
 name text NOT NULL CHECK(length(name) BETWEEN 1 AND 120 AND name=btrim(name) AND name !~ '[[:cntrl:]]'),
 config jsonb NOT NULL CHECK(jsonb_typeof(config)='object'),
 archived boolean NOT NULL DEFAULT false,
 revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE UNIQUE INDEX crm_analytics_reports_active_name ON private.crm_analytics_reports(owner_id,lower(name)) WHERE NOT archived;
CREATE INDEX crm_analytics_reports_owner_idx ON private.crm_analytics_reports(owner_id,id);
ALTER TABLE private.crm_analytics_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_analytics_reports FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_report_actor(p_token text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE actor uuid;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') OR NOT private.e1_has_explicit_permission(p_token,'analytics.canonical_view') THEN
  RAISE EXCEPTION 'Analytics access denied' USING errcode='42501';END IF;
 RETURN actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_actor(text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_report_lock_actor(p_token text)
RETURNS uuid LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $f$
DECLARE actor uuid;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501';END IF;
 actor:=private.crm_report_actor(p_token);
 PERFORM pg_advisory_xact_lock(hashtextextended('crm.analytics.report:'||actor::text,0));
 -- Revalidate after waiting; never use a caller-supplied owner ID.
 IF private.crm_report_actor(p_token) IS DISTINCT FROM actor THEN RAISE EXCEPTION 'Session changed' USING errcode='42501';END IF;
 RETURN actor;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_lock_actor(text) FROM PUBLIC,anon,authenticated,service_role;

-- Relative windows use the configured reporting timezone and a single server instant.
-- Fixed dates remain in the definition as a backward-compatible editing fallback.
CREATE FUNCTION private.crm_report_relative_bounds(p_period text,p_now timestamptz,p_zone text)
RETURNS date[] LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE today date; month_start date;
BEGIN
 IF p_now IS NULL OR p_zone IS NULL THEN RAISE EXCEPTION 'Invalid report clock' USING errcode='22023';END IF;
 today:=(p_now AT TIME ZONE p_zone)::date;
 month_start:=date_trunc('month',today::timestamp)::date;
 CASE p_period
 WHEN 'current_month' THEN RETURN ARRAY[month_start,(month_start+interval '1 month')::date];
 WHEN 'previous_month' THEN RETURN ARRAY[(month_start-interval '1 month')::date,month_start];
 WHEN 'last_7_days' THEN RETURN ARRAY[today-6,today+1];
 WHEN 'last_30_days' THEN RETURN ARRAY[today-29,today+1];
 ELSE RAISE EXCEPTION 'Invalid relative period' USING errcode='22023';
 END CASE;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_relative_bounds(text,timestamptz,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_validate_report_config(p_config jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE allowed text[]; a date; b date; zone text; m jsonb;
BEGIN
 IF jsonb_typeof(p_config) IS DISTINCT FROM 'object' OR pg_column_size(p_config)>8192
 OR NOT(p_config ?& ARRAY['version','mode','from','until','process_id','metrics'])
 OR (p_config-ARRAY['version','mode','from','until','process_id','metrics','period'])<>'{}'::jsonb
 OR p_config->'version' IS DISTINCT FROM '1'::jsonb OR jsonb_typeof(p_config->'mode') IS DISTINCT FROM 'string'
 OR p_config->>'mode' NOT IN ('cohort','flow') THEN RAISE EXCEPTION 'Invalid report config' USING errcode='22023';END IF;
 IF p_config?'period' AND (jsonb_typeof(p_config->'period') IS DISTINCT FROM 'string' OR p_config->>'period' NOT IN ('fixed','current_month','previous_month','last_7_days','last_30_days')) THEN RAISE EXCEPTION 'Invalid report period mode' USING errcode='22023';END IF;
 IF jsonb_typeof(p_config->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(p_config->'until') IS DISTINCT FROM 'string'
 OR p_config->>'from' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR p_config->>'until' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 THEN RAISE EXCEPTION 'Invalid report dates' USING errcode='22023';END IF;
 BEGIN a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;
 EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RAISE EXCEPTION 'Invalid report dates' USING errcode='22023';END;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 PERFORM private.crm_analytics_period(a,b,zone);
 IF p_config->'process_id'<>'null'::jsonb AND (jsonb_typeof(p_config->'process_id') IS DISTINCT FROM 'string' OR p_config->>'process_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RAISE EXCEPTION 'Invalid process filter' USING errcode='22023';END IF;
 allowed:=CASE p_config->>'mode' WHEN 'cohort' THEN ARRAY['created','open_now','terminal_now','created_by_day','stage_distribution','by_process','by_department','by_team'] ELSE ARRAY['transitions','terminal_entries','outcomes','duration_by_mode','stage_visits','process_sla','stage_sla'] END;
 IF jsonb_typeof(p_config->'metrics') IS DISTINCT FROM 'array' OR jsonb_array_length(p_config->'metrics') NOT BETWEEN 1 AND cardinality(allowed) THEN RAISE EXCEPTION 'Invalid report metrics' USING errcode='22023';END IF;
 FOR m IN SELECT value FROM jsonb_array_elements(p_config->'metrics') LOOP
  IF jsonb_typeof(m) IS DISTINCT FROM 'string' OR NOT(m#>>'{}'=ANY(allowed)) THEN RAISE EXCEPTION 'Unsupported report metric' USING errcode='22023';END IF;
 END LOOP;
 IF (SELECT count(DISTINCT value) FROM jsonb_array_elements(p_config->'metrics'))<>jsonb_array_length(p_config->'metrics') THEN RAISE EXCEPTION 'Duplicate metric' USING errcode='22023';END IF;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_validate_report_config(jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION private.crm_report_snapshot(r private.crm_analytics_reports)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$ SELECT jsonb_build_object('id',r.id,'name',r.name,'config',r.config,'archived',r.archived,'revision',r.revision::text,'updated_at',r.updated_at) $f$;
REVOKE ALL ON FUNCTION private.crm_report_snapshot(private.crm_analytics_reports) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_reports_list(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token);
BEGIN
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(private.crm_report_snapshot(r) ORDER BY r.archived,lower(r.name),r.id) FROM private.crm_analytics_reports r WHERE r.owner_id=actor),'[]'::jsonb));
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_reports_list(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_reports_list(text) TO service_role;

CREATE FUNCTION public.local_crm_report_save(p_token text,p_report uuid,p_revision bigint,p_name text,p_config jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_reports%ROWTYPE; nm text:=btrim(p_name);
BEGIN
 IF nm IS NULL OR length(nm) NOT BETWEEN 1 AND 120 OR nm ~ '[[:cntrl:]]' OR (p_report IS NULL)<>(p_revision IS NULL) OR p_revision<0 THEN RAISE EXCEPTION 'Invalid report identity or name' USING errcode='22023';END IF;
 PERFORM private.crm_validate_report_config(p_config);
 IF p_report IS NULL THEN
  IF (SELECT count(*) FROM private.crm_analytics_reports WHERE owner_id=actor)>=100 OR (SELECT count(*) FROM private.crm_analytics_reports WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Personal report limit' USING errcode='22023';END IF;
  INSERT INTO private.crm_analytics_reports(owner_id,name,config) VALUES(actor,nm,p_config) RETURNING * INTO r;
 ELSE
  SELECT * INTO r FROM private.crm_analytics_reports WHERE id=p_report AND owner_id=actor AND NOT archived FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Report unavailable' USING errcode='42501';END IF;
  IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Report changed' USING errcode='40001';END IF;
  IF (r.name,r.config) IS DISTINCT FROM (nm,p_config) THEN
   UPDATE private.crm_analytics_reports SET name=nm,config=p_config,revision=revision+1,updated_at=clock_timestamp() WHERE id=r.id RETURNING * INTO r;
  END IF;
 END IF;
 RETURN private.crm_report_snapshot(r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_save(text,uuid,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_save(text,uuid,bigint,text,jsonb) TO service_role;

CREATE FUNCTION public.local_crm_report_archive_set(p_token text,p_report uuid,p_revision bigint,p_archived boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_lock_actor(p_token); r private.crm_analytics_reports%ROWTYPE;
BEGIN
 IF p_archived IS NULL OR p_revision IS NULL OR p_revision<0 THEN RAISE EXCEPTION 'Invalid archive request' USING errcode='22023';END IF;
 SELECT * INTO r FROM private.crm_analytics_reports WHERE id=p_report AND owner_id=actor FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Report unavailable' USING errcode='42501';END IF;
 IF r.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'Report changed' USING errcode='40001';END IF;
 IF r.archived IS DISTINCT FROM p_archived THEN
  IF NOT p_archived AND (SELECT count(*) FROM private.crm_analytics_reports WHERE owner_id=actor AND NOT archived)>=50 THEN RAISE EXCEPTION 'Personal report limit' USING errcode='22023';END IF;
  UPDATE private.crm_analytics_reports SET archived=p_archived,revision=revision+1,updated_at=clock_timestamp() WHERE id=r.id RETURNING * INTO r;
 END IF;
 RETURN private.crm_report_snapshot(r);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_archive_set(text,uuid,bigint,boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_archive_set(text,uuid,bigint,boolean) TO service_role;

-- Filter choices expose names only for processes with currently authorized rows.
-- Keyset pagination, no unrestricted process directory or saved name snapshot.
CREATE FUNCTION public.local_crm_report_processes(p_token text,p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb;
BEGIN
 WITH page AS MATERIALIZED (
  SELECT p.id,p.name FROM private.e1_processes p
  WHERE (p_after IS NULL OR p.id>p_after) AND EXISTS(
   SELECT 1 FROM private.crm_requests q WHERE q.process_id=p.id AND private.crm_has_request_permission_for_user(actor,'analytics.canonical_view',q.id))
  ORDER BY p.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END) INTO result FROM items;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_processes(text,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_processes(text,uuid) TO service_role;

-- Fixed metric projection. Reuse scoped, bounded analytical RPCs; no dynamic SQL.
CREATE FUNCTION private.crm_report_project(p_config jsonb,p_result jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE k text; v jsonb; out_metrics jsonb:='{}';
BEGIN
 FOR k IN SELECT value FROM jsonb_array_elements_text(p_config->'metrics') LOOP
  IF k IN ('duration_by_mode','process_sla') AND jsonb_typeof(p_result->'duration_by_mode') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  IF k IN ('stage_visits','stage_sla') AND jsonb_typeof(p_result->'stage_visits') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  CASE k
  WHEN 'duration_by_mode' THEN
   SELECT coalesce(jsonb_agg(x-ARRAY['process_sla_measured','process_sla_breached'] ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'duration_by_mode') WITH ORDINALITY t(x,ord);
  WHEN 'stage_visits' THEN
   SELECT coalesce(jsonb_agg(x-ARRAY['sla_measured','sla_breached'] ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'stage_visits') WITH ORDINALITY t(x,ord);
  WHEN 'process_sla' THEN
   SELECT coalesce(jsonb_agg(jsonb_build_object('time_mode',x->'time_mode','measured',x->'process_sla_measured','breached',x->'process_sla_breached') ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'duration_by_mode') WITH ORDINALITY t(x,ord);
  WHEN 'stage_sla' THEN
   SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',x->'process_id','process_name',x->'process_name','version_id',x->'version_id','version_no',x->'version_no','stage_id',x->'stage_id','stage_name',x->'stage_name','time_mode',x->'time_mode','measured',x->'sla_measured','breached',x->'sla_breached') ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'stage_visits') WITH ORDINALITY t(x,ord);
  ELSE v:=p_result->k;
  END CASE;
  IF v IS NULL THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  out_metrics:=out_metrics||jsonb_build_object(k,v);
 END LOOP;
 RETURN jsonb_build_object('from',p_result->'from','until',p_result->'until','timezone',p_result->'timezone','as_of',p_result->'as_of','excluded_incomplete_requests',coalesce(p_result->'excluded_incomplete_requests','"0"'::jsonb),'metrics',out_metrics);
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_project(jsonb,jsonb) FROM PUBLIC,anon,authenticated,service_role;

-- Optional creation-cohort breakdowns. Names only from groups with visible requests.
CREATE FUNCTION private.crm_report_cohort_breakdowns(p_actor uuid,p_from date,p_until date,p_process uuid,p_metrics jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; result jsonb; oversized boolean;
BEGIN
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 WITH visible AS MATERIALIZED (
  SELECT q.process_id,q.department_id,q.team_id,s.is_terminal
  FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period)
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission_for_user(p_actor,'analytics.canonical_view',q.id)
 ), grouped AS MATERIALIZED (
  SELECT d.metric,d.group_id,count(*) AS created,count(*) FILTER(WHERE NOT v.is_terminal) AS open_now,count(*) FILTER(WHERE v.is_terminal) AS terminal_now
  FROM visible v CROSS JOIN LATERAL (VALUES ('by_process',v.process_id),('by_department',v.department_id),('by_team',v.team_id)) d(metric,group_id)
  WHERE p_metrics?d.metric GROUP BY d.metric,d.group_id
 ), limits AS (
  SELECT coalesce(bool_or(n>200),false) AS exceeded FROM (SELECT count(*) n FROM grouped GROUP BY metric) x
 ), named AS (
  SELECT g.*,CASE g.metric WHEN 'by_process' THEN p.name WHEN 'by_department' THEN dep.name WHEN 'by_team' THEN t.name END AS group_name,
   CASE WHEN g.metric='by_team' THEN td.name ELSE NULL END AS department_name
  FROM grouped g
  LEFT JOIN private.e1_processes p ON g.metric='by_process' AND p.id=g.group_id
  LEFT JOIN private.e1_departments dep ON g.metric='by_department' AND dep.id=g.group_id
  LEFT JOIN private.e1_teams t ON g.metric='by_team' AND t.id=g.group_id
  LEFT JOIN private.e1_departments td ON td.id=t.department_id
  WHERE NOT (SELECT exceeded FROM limits)
 ), buckets AS (
  SELECT metric,jsonb_agg(jsonb_build_object('group_id',group_id,'group_name',group_name,'department_name',department_name,
    'created',created::text,'open_now',open_now::text,'terminal_now',terminal_now::text) ORDER BY group_name NULLS LAST,group_id NULLS LAST) AS rows
  FROM named GROUP BY metric
 )
 SELECT coalesce(jsonb_object_agg(k,coalesce(b.rows,'[]'::jsonb)),'{}'::jsonb),(SELECT exceeded FROM limits)
 INTO result,oversized
 FROM unnest(ARRAY['by_process','by_department','by_team']) AS keys(k) LEFT JOIN buckets b ON b.metric=k WHERE p_metrics?k;
 IF oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_report_cohort_breakdowns(uuid,date,date,uuid,jsonb) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_report_run(p_token text,p_config jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb; a date; b date; pr uuid; bounds date[]; zone text;
BEGIN
 PERFORM private.crm_validate_report_config(p_config);
 a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;pr:=(p_config->>'process_id')::uuid;
 IF coalesce(p_config->>'period','fixed')<>'fixed' THEN
  SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
  bounds:=private.crm_report_relative_bounds(p_config->>'period',statement_timestamp(),zone);
  a:=bounds[1];b:=bounds[2];
  PERFORM private.crm_analytics_period(a,b,zone);
 END IF;
 IF p_config->>'mode'='cohort' THEN
  IF (p_config->'metrics')?|ARRAY['created','open_now','terminal_now','created_by_day','stage_distribution'] THEN
   result:=public.local_crm_analytics_overview(p_token,a,b,pr);
  ELSE
   SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
   result:=jsonb_build_object('from',a,'until',b,'timezone',zone,'as_of',statement_timestamp());
  END IF;
  IF (p_config->'metrics')?|ARRAY['by_process','by_department','by_team'] THEN
   result:=result||private.crm_report_cohort_breakdowns(actor,a,b,pr,p_config->'metrics');
  END IF;
 ELSE result:=public.local_crm_analytics_flow(p_token,a,b,pr);END IF;
 RETURN private.crm_report_project(p_config,result);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_run(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_run(text,jsonb) TO service_role;

-- Live cohort drill-down: explicit reporting permission AND card visibility.
-- Only a fixed minimal identity projection; no dynamic fields, history, titles or descriptions.
CREATE FUNCTION public.local_crm_report_drilldown(p_token text,p_config jsonb,p_zone text,p_metric text,p_bucket jsonb,p_after uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); zone text; period tstzrange; a date; b date; pr uuid;
 day_filter date; group_id uuid; version_filter uuid; stage_filter uuid; process_filter uuid; state_filter text; result jsonb;
BEGIN
 PERFORM private.crm_validate_report_config(p_config);
 IF p_config->>'mode'<>'cohort' OR coalesce(p_config->>'period','fixed')<>'fixed'
 OR p_metric IS NULL OR NOT (p_config->'metrics'?p_metric) OR jsonb_typeof(p_bucket) IS DISTINCT FROM 'object' OR pg_column_size(p_bucket)>1024 THEN
  RAISE EXCEPTION 'Invalid drilldown' USING errcode='22023';END IF;
 SELECT timezone INTO STRICT zone FROM private.crm_system_settings WHERE singleton;
 IF p_zone IS DISTINCT FROM zone THEN RAISE EXCEPTION 'Reporting timezone changed' USING errcode='40001';END IF;
 a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;pr:=(p_config->>'process_id')::uuid;
 period:=private.crm_analytics_period(a,b,zone);
 IF p_metric IN ('created','open_now','terminal_now') THEN
  IF p_bucket<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid total bucket' USING errcode='22023';END IF;
  state_filter:=p_metric;
 ELSIF p_metric='created_by_day' THEN
  IF (p_bucket-'day')<>'{}'::jsonb OR jsonb_typeof(p_bucket->'day') IS DISTINCT FROM 'string' OR p_bucket->>'day' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'Invalid day bucket' USING errcode='22023';END IF;
  day_filter:=(p_bucket->>'day')::date;
  IF day_filter<a OR day_filter>=b THEN RAISE EXCEPTION 'Day outside period' USING errcode='22023';END IF;
  period:=private.crm_analytics_period(day_filter,day_filter+1,zone);
 ELSIF p_metric='stage_distribution' THEN
  IF NOT(p_bucket?&ARRAY['process_id','version_id','stage_id']) OR (p_bucket-ARRAY['process_id','version_id','stage_id'])<>'{}'::jsonb
  OR EXISTS(SELECT 1 FROM jsonb_each(p_bucket) x WHERE jsonb_typeof(x.value)<>'string' OR x.value#>>'{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RAISE EXCEPTION 'Invalid stage bucket' USING errcode='22023';END IF;
  process_filter:=(p_bucket->>'process_id')::uuid;version_filter:=(p_bucket->>'version_id')::uuid;stage_filter:=(p_bucket->>'stage_id')::uuid;
 ELSIF p_metric IN ('by_process','by_department','by_team') THEN
  IF NOT(p_bucket?&ARRAY['group_id','state']) OR (p_bucket-ARRAY['group_id','state'])<>'{}'::jsonb
  OR jsonb_typeof(p_bucket->'state') IS DISTINCT FROM 'string' OR p_bucket->>'state' NOT IN ('created','open_now','terminal_now')
  OR (p_bucket->'group_id'<>'null'::jsonb AND (jsonb_typeof(p_bucket->'group_id') IS DISTINCT FROM 'string' OR p_bucket->>'group_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')) THEN RAISE EXCEPTION 'Invalid dimension bucket' USING errcode='22023';END IF;
  group_id:=(p_bucket->>'group_id')::uuid;state_filter:=p_bucket->>'state';
 ELSE RAISE EXCEPTION 'Unsupported drilldown metric' USING errcode='22023';END IF;
 WITH page AS MATERIALIZED (
  SELECT q.id,q.number,q.created_at FROM private.crm_requests q JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period) AND (pr IS NULL OR q.process_id=pr)
   AND (p_after IS NULL OR q.id>p_after)
   AND (state_filter IS NULL OR state_filter='created' OR (state_filter='open_now' AND NOT s.is_terminal) OR (state_filter='terminal_now' AND s.is_terminal))
   AND (p_metric<>'stage_distribution' OR (q.process_id=process_filter AND q.version_id=version_filter AND q.stage_id=stage_filter))
   AND (p_metric<>'by_process' OR q.process_id IS NOT DISTINCT FROM group_id)
   AND (p_metric<>'by_department' OR q.department_id IS NOT DISTINCT FROM group_id)
   AND (p_metric<>'by_team' OR q.team_id IS NOT DISTINCT FROM group_id)
   AND private.crm_has_request_permission_for_user(actor,'analytics.canonical_view',q.id)
   AND private.crm_has_request_permission_for_user(actor,'tasks.view_details',q.id)
  ORDER BY q.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number::text,'created_at',created_at) ORDER BY id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END,'as_of',statement_timestamp()) INTO result FROM items;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,uuid) TO service_role;
