-- E6.2c: independent aggregate analytics permission, no default grants.
INSERT INTO public.app_permissions(key,label,group_name) VALUES('analytics.canonical_view','Просматривать универсальную агрегированную аналитику','Аналитика') ON CONFLICT(key) DO NOTHING;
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
 IF p_key IS NULL OR NOT (p_key=ANY(ARRAY['tasks.view_details','tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url','tasks.create','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view']))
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
AS $function$ SELECT ARRAY['tasks.create','tasks.view_details','tasks.edit_description','requests.transition','tasks.assign','history.view','requests.wip_override','requests.wip_audit_view','requests.approve_transition','requests.edit_fields','analytics.canonical_view']::text[]; $function$;
CREATE OR REPLACE FUNCTION public.local_crm_analytics_catalog(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 RETURN '{"version":2,"permission":"analytics.canonical_view","metrics":[{"key":"created","unit":"count","basis":"creation_cohort"},{"key":"open_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"terminal_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"created_by_day","unit":"count","basis":"creation_date_in_system_timezone"},{"key":"stage_distribution","unit":"count","basis":"current_versioned_stage_of_creation_cohort"}],"max_days":366,"max_stage_groups":200}'::jsonb;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_catalog(text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_catalog(text) TO service_role;

CREATE OR REPLACE FUNCTION public.local_crm_analytics_overview(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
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
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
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

CREATE OR REPLACE FUNCTION public.local_crm_analytics_flow(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE zone text; period tstzrange; cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 -- First bound candidate requests. Never truncate returned statistics silently.
 WITH ids AS MATERIALIZED (
  SELECT DISTINCT e.request_id FROM private.crm_request_events e JOIN private.crm_requests q ON q.id=e.request_id
  WHERE e.action='request.transitioned' AND e.created_at>=lower(period) AND e.created_at<upper(period) AND e.created_at<=cutoff
   AND (p_process IS NULL OR q.process_id=p_process)
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
  LIMIT 1001
 ), histories AS MATERIALIZED (
  SELECT q.id,q.process_id,q.version_id,q.created_at,q.stage_id,q.revision,i.id AS initial_stage,
    h.total,h.min_rev,h.max_rev,h.valid_creation,h.valid_stages,h.flow_count,h.events
  FROM ids JOIN private.crm_requests q ON q.id=ids.request_id
  JOIN private.crm_process_stages i ON i.version_id=q.version_id AND i.is_initial
  CROSS JOIN LATERAL (
   SELECT count(*) AS total,min(e.revision) AS min_rev,max(e.revision) AS max_rev,
    count(*) FILTER(WHERE e.revision=0 AND e.action='request.created')=1 AS valid_creation,
    coalesce(bool_and(CASE WHEN e.action='request.transitioned' THEN EXISTS(
     SELECT 1 FROM private.crm_process_transitions t WHERE t.version_id=q.version_id AND t.from_stage_id::text=e.changed_fields->>'from_stage_id' AND t.to_stage_id::text=e.changed_fields->>'to_stage_id'
    ) ELSE true END),true) AS valid_stages,
    count(*) FILTER(WHERE e.action='request.transitioned') AS flow_count,
    coalesce(jsonb_agg(jsonb_build_object('revision',e.revision,'from',e.changed_fields->>'from_stage_id','to',e.changed_fields->>'to_stage_id','at',e.created_at) ORDER BY e.revision) FILTER(WHERE e.action='request.transitioned' AND e.revision<=q.revision),'[]'::jsonb) AS events
   FROM (SELECT * FROM private.crm_request_events x WHERE x.request_id=q.id ORDER BY x.revision LIMIT 10001) e
  ) h
  WHERE (SELECT count(*) FROM ids)<=1000
 ), reconstructed AS MATERIALIZED (
  SELECT h.*,CASE WHEN h.total-1=h.revision AND h.min_rev=0 AND h.max_rev=h.revision AND h.valid_creation AND h.valid_stages AND h.total<=10000
   THEN private.crm_flow_intervals(h.initial_stage::text,h.stage_id::text,h.created_at,h.events,cutoff) ELSE NULL END AS intervals
  FROM histories h
 ), visits AS MATERIALIZED (
  SELECT r.id,r.process_id,r.version_id,r.created_at,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'departed')::timestamptz AS departed,(a->>'seconds')::numeric AS seconds
  FROM reconstructed r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS (
  SELECT v.*,s.name AS stage_name,d.is_terminal AS terminal
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_stats AS (
  SELECT process_id,version_id,stage_id,stage_name,count(*) AS visits,round(avg(seconds),3) AS mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3) AS median_seconds
  FROM measured GROUP BY process_id,version_id,stage_id,stage_name
 ), completions AS (
  SELECT extract(epoch FROM departed-created_at) AS seconds FROM measured WHERE terminal
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',cutoff,
  'transitions',(SELECT count(*)::text FROM measured),'terminal_entries',(SELECT count(*)::text FROM completions),
  'lead_mean_seconds',(SELECT round(avg(seconds),3)::text FROM completions),
  'lead_median_seconds',(SELECT round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3)::text FROM completions),
  'excluded_incomplete_requests',(SELECT count(*)::text FROM reconstructed WHERE intervals IS NULL),
  'stage_visits',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'visits',s.visits::text,'mean_seconds',s.mean_seconds::text,'median_seconds',s.median_seconds::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_stats ORDER BY process_id,version_id,stage_id LIMIT 200) s JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_stats),(SELECT count(*) FROM ids),EXISTS(SELECT 1 FROM histories WHERE total>10000) INTO result,groups,candidates,oversized;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_analytics_flow(text,date,date,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_analytics_flow(text,date,date,uuid) TO service_role;

