-- E6.3b: apply immutable version analytics policies to historical flow.
-- Independent permission remains the sole row-level reporting authority.
CREATE OR REPLACE FUNCTION public.local_crm_analytics_catalog(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
BEGIN
 IF private.local_actor(p_token) IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000';END IF;
 IF NOT private.crm_module_is_enabled('canonical_analytics') THEN RAISE EXCEPTION 'Analytics module disabled' USING errcode='42501';END IF;
 RETURN '{"version":3,"permission":"analytics.canonical_view","metrics":[{"key":"created","unit":"count","basis":"creation_cohort"},{"key":"open_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"terminal_now","unit":"count","basis":"current_stage_of_creation_cohort"},{"key":"created_by_day","unit":"count","basis":"creation_date_in_system_timezone"},{"key":"stage_distribution","unit":"count","basis":"current_versioned_stage_of_creation_cohort"},{"key":"transitions","unit":"count","basis":"transition_period"},{"key":"terminal_entries","unit":"count","basis":"transition_period"},{"key":"outcomes","unit":"count","basis":"terminal_entry_version_classification"},{"key":"duration_by_mode","unit":"seconds","basis":"terminal_entry_lead_cycle_version_time_policy"},{"key":"stage_visits","unit":"seconds","basis":"closed_visits_version_time_policy"},{"key":"process_sla","unit":"count","basis":"terminal_entry_lead_target"},{"key":"stage_sla","unit":"count","basis":"closed_visit_target"}],"max_days":366,"max_stage_groups":200,"max_flow_requests":1000,"max_flow_events":20000,"max_working_day_budget":100000}'::jsonb;
END;
$f$;

-- Count at most 20,001 rows before assembling any history JSON.
CREATE FUNCTION private.crm_flow_event_budget_exceeded(p_ids uuid[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT count(*)>20000 FROM (
  SELECT 1 FROM unnest(p_ids) AS i(id)
  JOIN private.crm_request_events e ON e.request_id=i.id
  LIMIT 20001
 ) bounded
$f$;
REVOKE ALL ON FUNCTION private.crm_flow_event_budget_exceeded(uuid[]) FROM PUBLIC,anon,authenticated,service_role;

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
  SELECT q.id AS request_id FROM private.crm_requests q
  WHERE (p_process IS NULL OR q.process_id=p_process)
   AND EXISTS(SELECT 1 FROM private.crm_request_events e WHERE e.request_id=q.id AND e.action='request.transitioned'
     AND e.created_at>=lower(period) AND e.created_at<upper(period) AND e.created_at<=cutoff)
   AND private.crm_has_request_permission(p_token,'analytics.canonical_view',q.id)
  LIMIT 1001
 ), eligible AS MATERIALIZED (
  SELECT q.id,q.process_id,q.version_id,q.created_at,q.stage_id,q.revision,i.id AS initial_stage,v.analytics_policy AS policy
  FROM ids JOIN private.crm_requests q ON q.id=ids.request_id
  JOIN private.crm_process_versions v ON v.id=q.version_id AND v.process_id=q.process_id
  JOIN private.crm_process_stages i ON i.version_id=q.version_id AND i.is_initial
 ), work_budget AS MATERIALIZED (
  SELECT CASE WHEN (SELECT count(*) FROM ids)>1000 THEN true
   WHEN coalesce(sum(CASE WHEN policy->>'time_mode'='working' THEN greatest(0,ceil(extract(epoch FROM cutoff-created_at)/86400))+2 ELSE 0 END),0)>100000 THEN true
   ELSE private.crm_flow_event_budget_exceeded(coalesce(array_agg(id),ARRAY[]::uuid[])) END AS exceeded
  FROM eligible
 ), histories AS MATERIALIZED (
  SELECT q.*,h.total,h.min_rev,h.max_rev,h.valid_creation,h.valid_stages,h.flow_count,h.events
  FROM (SELECT * FROM eligible WHERE NOT (SELECT exceeded FROM work_budget)) q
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
 ), reconstructed AS MATERIALIZED (
  SELECT h.*,CASE WHEN h.total-1=h.revision AND h.min_rev=0 AND h.max_rev=h.revision AND h.valid_creation AND h.valid_stages AND h.total<=10000
   THEN private.crm_flow_intervals(h.initial_stage::text,h.stage_id::text,h.created_at,h.events,cutoff) ELSE NULL END AS intervals
  FROM histories h WHERE NOT (SELECT exceeded FROM work_budget)
 ), cycle_starts AS MATERIALIZED (
  SELECT r.*, (SELECT min((a->>'entered')::timestamptz) FROM jsonb_array_elements(r.intervals) a WHERE a->>'stage_id'=r.policy->>'cycle_start_stage_id') AS cycle_started
  FROM reconstructed r
 ), visits AS MATERIALIZED (
  SELECT r.id,r.process_id,r.version_id,r.created_at,r.policy,r.cycle_started,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'entered')::timestamptz AS entered,(a->>'departed')::timestamptz AS departed
  FROM cycle_starts r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS MATERIALIZED (
  SELECT v.*,s.name AS stage_name,d.is_terminal AS terminal,
    coalesce(v.policy->>'time_mode','calendar') AS time_mode,
    private.crm_policy_seconds(v.policy,v.entered,v.departed) AS seconds,
    (v.policy->'stage_sla_minutes'->>v.stage_id)::numeric*60 AS target_seconds
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_stats AS (
  SELECT process_id,version_id,stage_id,stage_name,time_mode,count(*) AS visits,count(seconds) AS measured_visits,
   round(sum(seconds),3) AS total_seconds,round(avg(seconds),3) AS mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY seconds::double precision)::numeric,3) AS median_seconds,
   count(*) FILTER(WHERE seconds IS NOT NULL AND target_seconds IS NOT NULL) AS sla_measured,
   count(*) FILTER(WHERE seconds>target_seconds) AS sla_breached
  FROM measured GROUP BY process_id,version_id,stage_id,stage_name,time_mode
 ), completions AS MATERIALIZED (
  SELECT time_mode,coalesce(policy->'outcomes'->>to_stage_id,'unclassified') AS outcome,
   private.crm_policy_seconds(policy,created_at,departed) AS lead_seconds,
   private.crm_policy_seconds(policy,cycle_started,departed) AS cycle_seconds,
   (policy->>'process_sla_minutes')::numeric*60 AS target_seconds
  FROM measured WHERE terminal
 ), duration_stats AS (
  SELECT time_mode,count(*) AS terminals,count(lead_seconds) AS lead_measured,count(cycle_seconds) AS cycle_measured,
   round(avg(lead_seconds),3) AS lead_mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY lead_seconds::double precision)::numeric,3) AS lead_median_seconds,
   round(avg(cycle_seconds),3) AS cycle_mean_seconds,
   round(percentile_cont(0.5) WITHIN GROUP(ORDER BY cycle_seconds::double precision)::numeric,3) AS cycle_median_seconds,
   count(*) FILTER(WHERE lead_seconds IS NOT NULL AND target_seconds IS NOT NULL) AS process_sla_measured,
   count(*) FILTER(WHERE lead_seconds>target_seconds) AS process_sla_breached
  FROM completions GROUP BY time_mode
 ), outcome_keys AS (
  SELECT unnest(ARRAY['success','failure','cancelled','other','unclassified']) AS outcome
 ), outcome_counts AS (
  SELECT outcome,count(*) AS total FROM completions GROUP BY outcome
 )
 SELECT jsonb_build_object('timezone',zone,'from',p_from,'until',p_until,'as_of',cutoff,
  'transitions',(SELECT count(*)::text FROM measured),'terminal_entries',(SELECT count(*)::text FROM completions),
  'outcomes',(SELECT jsonb_object_agg(k.outcome,coalesce(c.total,0)::text) FROM outcome_keys k LEFT JOIN outcome_counts c USING(outcome)),
  'duration_by_mode',(SELECT coalesce(jsonb_agg(jsonb_build_object('time_mode',d.time_mode,'terminals',d.terminals::text,'lead_measured',d.lead_measured::text,'cycle_measured',d.cycle_measured::text,'lead_mean_seconds',d.lead_mean_seconds::text,'lead_median_seconds',d.lead_median_seconds::text,'cycle_mean_seconds',d.cycle_mean_seconds::text,'cycle_median_seconds',d.cycle_median_seconds::text,'process_sla_measured',d.process_sla_measured::text,'process_sla_breached',d.process_sla_breached::text) ORDER BY d.time_mode),'[]'::jsonb) FROM duration_stats d),
  'excluded_incomplete_requests',(SELECT count(*)::text FROM reconstructed WHERE intervals IS NULL),
  'stage_visits',(SELECT coalesce(jsonb_agg(jsonb_build_object('process_id',s.process_id,'process_name',p.name,'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'time_mode',s.time_mode,'visits',s.visits::text,'measured_visits',s.measured_visits::text,'total_seconds',s.total_seconds::text,'mean_seconds',s.mean_seconds::text,'median_seconds',s.median_seconds::text,'sla_measured',s.sla_measured::text,'sla_breached',s.sla_breached::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_stats ORDER BY process_id,version_id,stage_id LIMIT 200) s JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id)),
 (SELECT count(*) FROM stage_stats),(SELECT count(*) FROM ids),
 (EXISTS(SELECT 1 FROM histories WHERE total>10000) OR (SELECT exceeded FROM work_budget)) INTO result,groups,candidates,oversized;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$f$;
