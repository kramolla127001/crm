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

CREATE FUNCTION private.crm_validate_report_config(p_config jsonb)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE allowed text[]; a date; b date; zone text; m jsonb;
BEGIN
 IF jsonb_typeof(p_config) IS DISTINCT FROM 'object' OR pg_column_size(p_config)>8192
 OR NOT(p_config ?& ARRAY['version','mode','from','until','process_id','metrics'])
 OR (p_config-ARRAY['version','mode','from','until','process_id','metrics'])<>'{}'::jsonb
 OR p_config->'version' IS DISTINCT FROM '1'::jsonb OR jsonb_typeof(p_config->'mode') IS DISTINCT FROM 'string'
 OR p_config->>'mode' NOT IN ('cohort','flow') THEN RAISE EXCEPTION 'Invalid report config' USING errcode='22023';END IF;
 IF jsonb_typeof(p_config->'from') IS DISTINCT FROM 'string' OR jsonb_typeof(p_config->'until') IS DISTINCT FROM 'string'
 OR p_config->>'from' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' OR p_config->>'until' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 THEN RAISE EXCEPTION 'Invalid report dates' USING errcode='22023';END IF;
 BEGIN a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;
 EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RAISE EXCEPTION 'Invalid report dates' USING errcode='22023';END;
 SELECT timezone INTO zone FROM private.crm_system_settings WHERE singleton;
 PERFORM private.crm_analytics_period(a,b,zone);
 IF p_config->'process_id'<>'null'::jsonb AND (jsonb_typeof(p_config->'process_id') IS DISTINCT FROM 'string' OR p_config->>'process_id' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN RAISE EXCEPTION 'Invalid process filter' USING errcode='22023';END IF;
 allowed:=CASE p_config->>'mode' WHEN 'cohort' THEN ARRAY['created','open_now','terminal_now','created_by_day','stage_distribution'] ELSE ARRAY['transitions','terminal_entries','outcomes','duration_by_mode','stage_visits','process_sla','stage_sla'] END;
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

CREATE FUNCTION public.local_crm_report_run(p_token text,p_config jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid:=private.crm_report_actor(p_token); result jsonb; a date; b date; pr uuid;
BEGIN
 PERFORM private.crm_validate_report_config(p_config);
 a:=(p_config->>'from')::date;b:=(p_config->>'until')::date;pr:=(p_config->>'process_id')::uuid;
 IF p_config->>'mode'='cohort' THEN result:=public.local_crm_analytics_overview(p_token,a,b,pr);
 ELSE result:=public.local_crm_analytics_flow(p_token,a,b,pr);END IF;
 RETURN private.crm_report_project(p_config,result);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_report_run(text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_report_run(text,jsonb) TO service_role;
