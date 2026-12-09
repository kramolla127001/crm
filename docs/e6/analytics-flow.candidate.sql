-- E6.2b: historical flow metrics. Existing history is not rewritten.
ALTER TABLE private.crm_request_events ALTER COLUMN created_at SET DEFAULT clock_timestamp();
CREATE INDEX crm_events_flow_period_idx ON private.crm_request_events(created_at,request_id) WHERE action='request.transitioned';
CREATE INDEX crm_requests_creation_period_idx ON private.crm_requests(created_at,process_id);
-- Complement date-first paths for selective process and request-history probes.
CREATE INDEX crm_requests_process_creation_idx ON private.crm_requests(process_id,created_at);
CREATE INDEX crm_events_flow_request_period_idx ON private.crm_request_events(request_id,created_at) WHERE action='request.transitioned';

-- Pure chronological reconstruction. No table access or user-controlled SQL.
-- Input events must be ordered by revision, not timestamp. Non-flow events are
-- omitted by the caller, but the caller checks the complete revision sequence.
CREATE FUNCTION private.crm_flow_intervals(p_initial text,p_current text,p_created timestamptz,p_events jsonb,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path='' SET timezone='UTC'
AS $f$
DECLARE e jsonb; stage text:=p_initial; entered timestamptz:=p_created; departed timestamptz; prev_rev bigint:=0; rev bigint; intervals jsonb:='[]';
BEGIN
 IF p_initial IS NULL OR p_current IS NULL OR p_created IS NULL OR p_as_of IS NULL OR p_created>p_as_of
 OR jsonb_typeof(p_events) IS DISTINCT FROM 'array' OR jsonb_array_length(p_events)>10000 THEN RETURN NULL;END IF;
 FOR e IN SELECT value FROM jsonb_array_elements(p_events) LOOP
  IF jsonb_typeof(e) IS DISTINCT FROM 'object' OR jsonb_typeof(e->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(e->'to') IS DISTINCT FROM 'string'
   OR jsonb_typeof(e->'at') IS DISTINCT FROM 'string' OR jsonb_typeof(e->'revision') IS DISTINCT FROM 'number' THEN RETURN NULL;END IF;
  rev:=(e->>'revision')::bigint; departed:=(e->>'at')::timestamptz;
  IF rev<=prev_rev OR e->>'from' IS DISTINCT FROM stage OR e->>'to'=stage OR departed<entered OR departed>p_as_of THEN RETURN NULL;END IF;
  intervals:=intervals||jsonb_build_array(jsonb_build_object('revision',rev,'stage_id',stage,'entered',entered,'departed',departed,'to_stage_id',e->>'to','seconds',extract(epoch FROM departed-entered)));
  prev_rev:=rev; stage:=e->>'to'; entered:=departed;
 END LOOP;
 IF stage IS DISTINCT FROM p_current THEN RETURN NULL;END IF;
 RETURN intervals;
EXCEPTION WHEN invalid_text_representation OR invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range THEN RETURN NULL;
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_flow_intervals(text,text,timestamptz,jsonb,timestamptz) FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_analytics_flow(p_token text,p_from date,p_until date,p_process uuid DEFAULT NULL)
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
   AND private.crm_has_request_permission(p_token,'tasks.view_details',q.id)
   AND private.crm_has_request_permission(p_token,'history.view',q.id)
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
