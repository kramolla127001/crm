-- E6.1/2a: first canonical analytics, only current request visibility.
-- All metrics are a creation-date cohort; not historical snapshots or SLA.
CREATE FUNCTION private.crm_analytics_period(p_from date,p_until date,p_zone text)
RETURNS tstzrange LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
BEGIN
 IF p_from IS NULL OR p_until IS NULL OR NOT isfinite(p_from) OR NOT isfinite(p_until)
 OR p_from<date '2000-01-01' OR p_until>date '2101-01-01'
 OR p_until<=p_from OR p_until-p_from>366 OR p_zone IS NULL
 OR NOT EXISTS(SELECT 1 FROM pg_catalog.pg_timezone_names WHERE name=p_zone)
 THEN RAISE EXCEPTION 'Invalid analytics period' USING errcode='22023';END IF;
 RETURN tstzrange(p_from::timestamp AT TIME ZONE p_zone,p_until::timestamp AT TIME ZONE p_zone,'[)');
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_analytics_period(date,date,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_catalog(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 RETURN '{"version":1,"permission":"tasks.view_details","metrics":[{"key":"created","unit":"count","basis":"creation_cohort"},{"key":"open_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"terminal_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"created_by_day","unit":"count","basis":"creation_date_in_system_timezone"},{"key":"stage_distribution","unit":"count","basis":"current_versioned_stage_of_creation_cohort"}],"max_days":366,"max_stage_groups":200}'::jsonb;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_catalog(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_catalog(text) TO service_role;

CREATE FUNCTION public.local_crm_analytics_overview(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; result jsonb; group_count bigint;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 WITH visible AS MATERIALIZED (
  SELECT q.process_id,q.version_id,q.stage_id,s.name AS stage_name,s.is_terminal,
   (q.created_at AT TIME ZONE zone)::date AS created_day
  FROM private.crm_requests q
  JOIN private.crm_process_stages s ON s.id=q.stage_id AND s.version_id=q.version_id
  WHERE q.created_at>=lower(period) AND q.created_at<upper(period)
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id)
 ), stage_counts AS (
  SELECT process_id,version_id,stage_id,stage_name,is_terminal,count(*) AS total
  FROM visible GROUP BY process_id,version_id,stage_id,stage_name,is_terminal
 ), daily AS (
  SELECT created_day,count(*) AS total FROM visible GROUP BY created_day
 ), days AS (
  SELECT p_from+i AS day FROM generate_series(0,p_until-p_from-1) i
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',statement_timestamp(),
  'created',(SELECT count(*)::text FROM visible),
  'open_now',(SELECT count(*)::text FROM visible WHERE NOT is_terminal),
  'terminal_now',(SELECT count(*)::text FROM visible WHERE is_terminal),
  'created_by_day',(SELECT jsonb_agg(jsonb_build_object('day',d.day,'count',coalesce(x.total,0)::text) ORDER BY d.day) FROM days d LEFT JOIN daily x ON x.created_day=d.day),
  'stage_distribution',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'terminal',s.is_terminal,'count',s.total::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_counts ORDER BY process_id,version_id,stage_id LIMIT 200) s
   JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_counts) INTO result,group_count;
 IF group_count>200 THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_overview(text,date,date,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_overview(text,date,date,uuid) TO service_role;
