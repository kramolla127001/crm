-- Analytics reads stable board and column labels. Keep historical measurement cohorts and existing authorization/drilldown contracts.
CREATE OR REPLACE FUNCTION public.local_crm_analytics_overview(p_token text, p_from date, p_until date, p_process uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE zone text; period tstzrange; result jsonb; group_count bigint;
BEGIN
 PERFORM private.crm_report_actor(p_token);
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 period:=private.crm_analytics_period(p_from,p_until,zone);
 WITH visible AS MATERIALIZED (
  SELECT q.process_id,q.version_id,q.stage_id,private.crm_stage_label(s.id) AS stage_name,s.is_terminal,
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
  'stage_distribution',(SELECT coalesce(jsonb_agg(jsonb_build_object('board_id',pb.board_id,'column_id',bm.column_id,'configuration_from',v.published_at,'process_id',s.process_id,'process_name',coalesce(b.name,p.name),'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'terminal',s.is_terminal,'count',s.total::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_counts ORDER BY process_id,version_id,stage_id LIMIT 200) s
   JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id
   LEFT JOIN private.crm_primary_boards pb ON pb.process_id=s.process_id LEFT JOIN private.crm_boards b ON b.id=pb.board_id
   LEFT JOIN private.crm_board_stage_map bm ON bm.board_id=pb.board_id AND bm.stage_id=s.stage_id)),
 (SELECT count(*) FROM stage_counts) INTO result,group_count;
 IF group_count>200 THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_analytics_flow(p_token text, p_from date, p_until date, p_process uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE zone text; period tstzrange; cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
BEGIN
 PERFORM private.crm_report_actor(p_token);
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
  SELECT v.*,private.crm_stage_label(s.id) AS stage_name,d.is_terminal AS terminal,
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
  'stage_visits',(SELECT coalesce(jsonb_agg(jsonb_build_object('board_id',pb.board_id,'column_id',bm.column_id,'configuration_from',v.published_at,'process_id',s.process_id,'process_name',coalesce(b.name,p.name),'version_id',s.version_id,'version_no',v.version_no,'stage_id',s.stage_id,'stage_name',s.stage_name,'time_mode',s.time_mode,'visits',s.visits::text,'measured_visits',s.measured_visits::text,'total_seconds',s.total_seconds::text,'mean_seconds',s.mean_seconds::text,'median_seconds',s.median_seconds::text,'sla_measured',s.sla_measured::text,'sla_breached',s.sla_breached::text) ORDER BY p.name,s.process_id,v.version_no,s.stage_name,s.stage_id),'[]'::jsonb)
   FROM (SELECT * FROM stage_stats ORDER BY process_id,version_id,stage_id LIMIT 200) s JOIN private.e1_processes p ON p.id=s.process_id JOIN private.crm_process_versions v ON v.id=s.version_id AND v.process_id=s.process_id
   LEFT JOIN private.crm_primary_boards pb ON pb.process_id=s.process_id LEFT JOIN private.crm_boards b ON b.id=pb.board_id
   LEFT JOIN private.crm_board_stage_map bm ON bm.board_id=pb.board_id AND bm.stage_id::text=s.stage_id)),
 (SELECT count(*) FROM stage_stats),(SELECT count(*) FROM ids),
 (EXISTS(SELECT 1 FROM histories WHERE total>10000) OR (SELECT exceeded FROM work_budget)) INTO result,groups,candidates,oversized;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.local_crm_report_processes(p_token text, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb;
BEGIN
 WITH page AS MATERIALIZED (
  SELECT p.id,b.name,pb.board_id FROM private.e1_processes p
  JOIN private.crm_primary_boards pb ON pb.process_id=p.id JOIN private.crm_boards b ON b.id=pb.board_id
  WHERE (p_after IS NULL OR p.id>p_after) AND EXISTS(
   SELECT 1 FROM private.crm_requests q WHERE q.process_id=p.id AND private.crm_has_request_permission_for_user(actor,'analytics.canonical_view',q.id))
  ORDER BY p.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'board_id',board_id,'name',name) ORDER BY id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT id FROM items ORDER BY id DESC LIMIT 1) ELSE NULL END) INTO result FROM items;
 RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_report_project(p_config jsonb, p_result jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
   SELECT coalesce(jsonb_agg(jsonb_build_object('board_id',x->'board_id','column_id',x->'column_id','configuration_from',x->'configuration_from','process_id',x->'process_id','process_name',x->'process_name','version_id',x->'version_id','version_no',x->'version_no','stage_id',x->'stage_id','stage_name',x->'stage_name','time_mode',x->'time_mode','measured',x->'sla_measured','breached',x->'sla_breached') ORDER BY ord),'[]'::jsonb) INTO v FROM jsonb_array_elements(p_result->'stage_visits') WITH ORDINALITY t(x,ord);
  ELSE v:=p_result->k;
  END CASE;
  IF v IS NULL THEN RAISE EXCEPTION 'Report metric unavailable' USING errcode='55000';END IF;
  out_metrics:=out_metrics||jsonb_build_object(k,v);
 END LOOP;
 RETURN jsonb_build_object('from',p_result->'from','until',p_result->'until','timezone',p_result->'timezone','as_of',p_result->'as_of','excluded_incomplete_requests',coalesce(p_result->'excluded_incomplete_requests','"0"'::jsonb),'metrics',out_metrics);
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_report_flow_drilldown(p_token text, p_actor uuid, period tstzrange, p_process uuid, p_metric text, p_bucket jsonb, p_after bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE cutoff timestamptz:=statement_timestamp(); result jsonb; groups bigint; candidates bigint; oversized boolean;
 process_filter uuid; version_filter uuid; stage_filter uuid; mode_filter text; count_filter text; outcome_filter text;
BEGIN
 IF p_metric IN ('transitions','terminal_entries') THEN
  IF p_bucket<>'{}'::jsonb THEN RAISE EXCEPTION 'Invalid flow total bucket' USING errcode='22023';END IF;
 ELSIF p_metric='outcomes' THEN
  IF (p_bucket-'outcome')<>'{}'::jsonb OR jsonb_typeof(p_bucket->'outcome') IS DISTINCT FROM 'string' OR p_bucket->>'outcome' NOT IN ('success','failure','cancelled','other','unclassified') THEN RAISE EXCEPTION 'Invalid outcome bucket' USING errcode='22023';END IF;
  outcome_filter:=p_bucket->>'outcome';
 ELSIF p_metric IN ('process_sla','duration_by_mode') THEN
  IF NOT(p_bucket?&ARRAY['time_mode','count']) OR (p_bucket-ARRAY['time_mode','count'])<>'{}'::jsonb
  OR jsonb_typeof(p_bucket->'time_mode') IS DISTINCT FROM 'string' OR p_bucket->>'time_mode' NOT IN ('calendar','working')
  OR jsonb_typeof(p_bucket->'count') IS DISTINCT FROM 'string'
  OR (p_metric='process_sla' AND p_bucket->>'count' NOT IN ('measured','breached'))
  OR (p_metric='duration_by_mode' AND p_bucket->>'count' NOT IN ('terminals','lead_measured','cycle_measured')) THEN RAISE EXCEPTION 'Invalid completion bucket' USING errcode='22023';END IF;
  mode_filter:=p_bucket->>'time_mode';count_filter:=p_bucket->>'count';
 ELSIF p_metric IN ('stage_visits','stage_sla') THEN
  IF NOT(p_bucket?&ARRAY['process_id','version_id','stage_id','time_mode','count']) OR (p_bucket-ARRAY['process_id','version_id','stage_id','time_mode','count'])<>'{}'::jsonb
  OR EXISTS(SELECT 1 FROM jsonb_each(p_bucket) x WHERE x.key IN ('process_id','version_id','stage_id') AND (jsonb_typeof(x.value)<>'string' OR x.value#>>'{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'))
  OR jsonb_typeof(p_bucket->'time_mode') IS DISTINCT FROM 'string' OR p_bucket->>'time_mode' NOT IN ('calendar','working')
  OR jsonb_typeof(p_bucket->'count') IS DISTINCT FROM 'string'
  OR (p_metric='stage_visits' AND p_bucket->>'count' NOT IN ('visits','measured_visits'))
  OR (p_metric='stage_sla' AND p_bucket->>'count' NOT IN ('measured','breached')) THEN RAISE EXCEPTION 'Invalid visit bucket' USING errcode='22023';END IF;
  process_filter:=(p_bucket->>'process_id')::uuid;version_filter:=(p_bucket->>'version_id')::uuid;stage_filter:=(p_bucket->>'stage_id')::uuid;mode_filter:=p_bucket->>'time_mode';count_filter:=p_bucket->>'count';
 ELSE RAISE EXCEPTION 'Unsupported flow drilldown metric' USING errcode='22023';END IF;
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
  SELECT r.id,r.process_id,r.version_id,r.created_at,r.policy,r.cycle_started,(a->>'revision')::bigint AS event_revision,a->>'stage_id' AS stage_id,a->>'to_stage_id' AS to_stage_id,
   (a->>'entered')::timestamptz AS entered,(a->>'departed')::timestamptz AS departed
  FROM cycle_starts r CROSS JOIN LATERAL jsonb_array_elements(r.intervals) a
  WHERE (a->>'departed')::timestamptz>=lower(period) AND (a->>'departed')::timestamptz<upper(period)
 ), measured AS MATERIALIZED (
  SELECT v.*,private.crm_stage_label(s.id) AS stage_name,private.crm_stage_label(d.id) AS to_stage_name,d.is_terminal AS terminal,
    coalesce(v.policy->>'time_mode','calendar') AS time_mode,
    private.crm_policy_seconds(v.policy,v.entered,v.departed) AS seconds,
    (v.policy->'stage_sla_minutes'->>v.stage_id)::numeric*60 AS target_seconds
  FROM visits v JOIN private.crm_process_stages s ON s.version_id=v.version_id AND s.id::text=v.stage_id
  JOIN private.crm_process_stages d ON d.version_id=v.version_id AND d.id::text=v.to_stage_id
 ), stage_groups AS (
  SELECT DISTINCT process_id,version_id,stage_id,stage_name,time_mode FROM measured
 ), detail_values AS MATERIALIZED (
  -- Lead and cycle use exactly the aggregate completion definitions. Never round before comparison.
  SELECT m.*,
   CASE WHEN p_metric='process_sla' OR (p_metric='duration_by_mode' AND count_filter<>'cycle_measured')
    THEN private.crm_policy_seconds(m.policy,m.created_at,m.departed)
    WHEN p_metric='duration_by_mode' THEN private.crm_policy_seconds(m.policy,m.cycle_started,m.departed)
    ELSE m.seconds END AS actual_seconds,
   CASE WHEN p_metric='process_sla' THEN (m.policy->>'process_sla_minutes')::numeric*60
    WHEN p_metric='stage_sla' THEN m.target_seconds ELSE NULL END AS sla_target
  FROM measured m WHERE (p_metric NOT IN ('process_sla','duration_by_mode') OR (m.terminal AND m.time_mode=mode_filter))
 ), page AS MATERIALIZED (
  SELECT m.id,e.id AS event_id,q.number,q.created_at,m.event_revision,m.stage_name,m.to_stage_name,m.entered,m.departed,m.time_mode,m.seconds,m.actual_seconds,m.sla_target
  FROM detail_values m JOIN private.crm_request_events e ON e.request_id=m.id AND e.revision=m.event_revision AND e.action='request.transitioned'
  JOIN private.crm_requests q ON q.id=m.id
  WHERE (p_after IS NULL OR e.id>p_after)
   AND (p_metric NOT IN ('terminal_entries','outcomes') OR m.terminal)
   AND (p_metric<>'outcomes' OR coalesce(m.policy->'outcomes'->>m.to_stage_id,'unclassified')=outcome_filter)
   AND (p_metric NOT IN ('stage_visits','stage_sla') OR (m.process_id=process_filter AND m.version_id=version_filter AND m.stage_id=stage_filter::text AND m.time_mode=mode_filter))
   AND (p_metric<>'stage_visits' OR count_filter='visits' OR m.seconds IS NOT NULL)
   AND (p_metric<>'duration_by_mode' OR count_filter='terminals' OR m.actual_seconds IS NOT NULL)
   AND (p_metric NOT IN ('process_sla','stage_sla') OR (m.actual_seconds IS NOT NULL AND m.sla_target IS NOT NULL AND (count_filter='measured' OR m.actual_seconds>m.sla_target)))
   AND private.crm_has_request_permission_for_user(p_actor,'analytics.canonical_view',m.id)
   AND private.crm_has_request_permission_for_user(p_actor,'tasks.view_details',m.id)
   AND private.crm_has_request_permission_for_user(p_actor,'history.view',m.id)
  ORDER BY e.id LIMIT 51
 ), items AS (SELECT * FROM page ORDER BY event_id LIMIT 50)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('id',id,'number',number::text,'created_at',created_at,'event_id',event_id::text,'event_revision',event_revision::text,'stage_name',stage_name,'to_stage_name',to_stage_name,'entered',entered,'departed',departed,'time_mode',time_mode,'seconds',round(seconds,3)::text)
  || CASE WHEN p_metric IN ('process_sla','stage_sla') THEN jsonb_build_object('actual_seconds',actual_seconds::text,'target_seconds',sla_target::text,'overrun_seconds',greatest(0,actual_seconds-sla_target)::text,'sla_breached',actual_seconds>sla_target)
    WHEN p_metric='duration_by_mode' THEN jsonb_build_object('actual_seconds',actual_seconds::text) ELSE '{}'::jsonb END ORDER BY event_id),'[]'::jsonb),
  'next_after',CASE WHEN (SELECT count(*) FROM page)>50 THEN (SELECT event_id::text FROM items ORDER BY event_id DESC LIMIT 1) ELSE NULL END,'as_of',cutoff),
  (SELECT count(*) FROM stage_groups),(SELECT count(*) FROM ids),
  (EXISTS(SELECT 1 FROM histories WHERE total>10000) OR (SELECT exceeded FROM work_budget))
 INTO result,groups,candidates,oversized FROM items;
 IF groups>200 OR candidates>1000 OR oversized THEN RAISE EXCEPTION 'Select narrower analytics filters' USING errcode='22023';END IF;
 RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION private.crm_report_cohort_breakdowns(p_actor uuid, p_from date, p_until date, p_process uuid, p_metrics jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
  SELECT g.*,CASE g.metric WHEN 'by_process' THEN coalesce(b.name,p.name) WHEN 'by_department' THEN dep.name WHEN 'by_team' THEN t.name END AS group_name,
   CASE WHEN g.metric='by_team' THEN td.name ELSE NULL END AS department_name
  FROM grouped g
  LEFT JOIN private.e1_processes p ON g.metric='by_process' AND p.id=g.group_id
  LEFT JOIN private.crm_primary_boards pb ON pb.process_id=p.id LEFT JOIN private.crm_boards b ON b.id=pb.board_id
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
$function$;
