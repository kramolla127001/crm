-- Disposable synthetic rehearsal: no application tables or persistent objects modified.
-- The budget query mirrors private.crm_flow_event_budget_exceeded in analytics-policy-flow.candidate.sql.
BEGIN;
CREATE TEMP TABLE perf_requests(id uuid PRIMARY KEY,process_id uuid NOT NULL,created_at timestamptz NOT NULL);
CREATE TEMP TABLE perf_events(request_id uuid NOT NULL,created_at timestamptz NOT NULL,revision bigint NOT NULL,action text NOT NULL);
INSERT INTO perf_requests SELECT md5(i::text)::uuid,md5((i%100)::text)::uuid,'2026-01-01'::timestamptz+(i%365)*interval '1 day' FROM generate_series(1,10000)i;
INSERT INTO perf_events SELECT md5(i::text)::uuid,'2026-01-01'::timestamptz+(i%365)*interval '1 day'+j*interval '1 minute',j,CASE WHEN j%5=0 THEN 'request.transitioned' ELSE 'request.changed' END FROM generate_series(1,10000)i CROSS JOIN generate_series(1,25)j;
CREATE UNIQUE INDEX ON perf_events(request_id,revision);
CREATE INDEX ON perf_events(created_at,request_id) WHERE action='request.transitioned';
CREATE INDEX perf_events_request_period ON perf_events(request_id,created_at) WHERE action='request.transitioned';
CREATE INDEX ON perf_requests(created_at,process_id);
CREATE INDEX perf_requests_process_creation ON perf_requests(process_id,created_at);
ANALYZE perf_requests;ANALYZE perf_events;
CREATE FUNCTION pg_temp.crm_flow_event_budget_exceeded(p_ids uuid[])
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT count(*)>20000 FROM (
  SELECT 1 FROM unnest(p_ids) AS i(id)
  JOIN pg_temp.perf_events e ON e.request_id=i.id
  LIMIT 20001
 ) bounded
$f$;
DO $t$ DECLARE a uuid[]; BEGIN
 SELECT array_agg(md5(i::text)::uuid) INTO a FROM generate_series(1,800)i;
 IF pg_temp.crm_flow_event_budget_exceeded(a) THEN RAISE EXCEPTION '20000 events rejected';END IF;
 IF NOT pg_temp.crm_flow_event_budget_exceeded(a||md5('801')::uuid) THEN RAISE EXCEPTION '20025 events accepted';END IF;
 IF pg_temp.crm_flow_event_budget_exceeded(ARRAY[]::uuid[]) THEN RAISE EXCEPTION 'Empty rejected';END IF;
END $t$;
-- Inspect the plan rather than hard-coding planner choices across PG versions.
-- No authorization predicate in this synthetic index-only comparison.
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT q.id FROM perf_requests q WHERE q.process_id=md5('12')::uuid AND EXISTS(
 SELECT 1 FROM perf_events e WHERE e.request_id=q.id AND e.action='request.transitioned'
 AND e.created_at>='2026-06-01'::timestamptz AND e.created_at<'2026-07-01'::timestamptz
) LIMIT 1001;
ROLLBACK;
