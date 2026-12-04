-- Snapshot of the applied Supabase migration crm_login_audit_rate_limits_20261124.
-- Keep this under backend/migrations (not Lovable-managed supabase/migrations).
-- No login/password/session/Turnstile tokens are persisted in security tables.
CREATE TABLE IF NOT EXISTS private.auth_login_events(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 created_at timestamptz NOT NULL DEFAULT now(),
 source_key text NOT NULL CHECK (source_key ~ '^[a-f0-9]{64}$'),
 login_key text NOT NULL CHECK (login_key ~ '^[a-f0-9]{64}$'),
 client_ip inet,
 user_agent text NOT NULL DEFAULT '',
 risk_score smallint NOT NULL DEFAULT 0 CHECK (risk_score BETWEEN 0 AND 100),
 result text NOT NULL DEFAULT 'preflight' CHECK(result IN (
  'preflight','success','invalid_credentials','locked','disabled',
  'challenge_required','challenge_failed','rate_limited','error')),
 account_id uuid REFERENCES public.app_users(id) ON DELETE SET NULL,
 turnstile_verified boolean NOT NULL DEFAULT false
);
CREATE INDEX IF NOT EXISTS auth_login_events_created_at_idx ON private.auth_login_events(created_at DESC);
CREATE INDEX IF NOT EXISTS auth_login_events_source_recent_idx ON private.auth_login_events(source_key,created_at DESC);
CREATE TABLE IF NOT EXISTS private.auth_rate_buckets(
 scope text NOT NULL CHECK(scope IN ('source','source_login')),
 key_digest text NOT NULL CHECK(key_digest ~ '^[a-f0-9]{64}$'),
 window_start timestamptz NOT NULL,
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts>=0),
 PRIMARY KEY(scope,key_digest,window_start)
);
ALTER TABLE private.auth_login_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.auth_rate_buckets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.auth_login_events FROM PUBLIC, anon, authenticated;
REVOKE ALL ON private.auth_rate_buckets FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE private.auth_login_events_id_seq FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.crm_auth_preflight(p_source_key text, p_login_key text, p_ip text, p_user_agent text, p_turnstile_enabled boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 bucket timestamptz := date_bin('5 minutes',now(),'2000-01-01 UTC'::timestamptz);
 source_count integer := 0;
 paired_count integer := 0;
 event_id bigint;
 score integer := 0;
 rate_limited boolean := false;
 requirement boolean := false;
 safe_ip inet;
BEGIN
 IF p_source_key IS NULL OR p_source_key !~ '^[a-f0-9]{64}$'
    OR p_login_key IS NULL OR p_login_key !~ '^[a-f0-9]{64}$' THEN
  RAISE EXCEPTION 'Invalid security lookup key' USING errcode='22023';
 END IF;
 IF p_ip IS NOT NULL AND p_ip<>'' THEN
  safe_ip:=p_ip::inet;
  INSERT INTO private.auth_rate_buckets(scope,key_digest,window_start,attempts)
  VALUES('source',p_source_key,bucket,1)
  ON CONFLICT(scope,key_digest,window_start)
  DO UPDATE SET attempts=private.auth_rate_buckets.attempts+1
  RETURNING attempts INTO source_count;
 ELSE
  score:=score+40;
 END IF;
 INSERT INTO private.auth_rate_buckets(scope,key_digest,window_start,attempts)
 VALUES('source_login',p_login_key,bucket,1)
 ON CONFLICT(scope,key_digest,window_start)
 DO UPDATE SET attempts=private.auth_rate_buckets.attempts+1
 RETURNING attempts INTO paired_count;
 -- Start challenge before the hard limit; high-volume traffic is throttled
 -- even when Cloudflare integration has not yet been configured.
 score:=score
    + CASE WHEN source_count>=30 THEN 30 WHEN source_count>=9 THEN 25 ELSE 0 END
    + CASE WHEN paired_count>=6 THEN 55 WHEN paired_count>=3 THEN 40 ELSE 0 END
    + CASE WHEN btrim(coalesce(p_user_agent,''))='' THEN 10 ELSE 0 END;
 score:=least(score,100);
 rate_limited:=(source_count>60 OR paired_count>12);
 requirement:=p_turnstile_enabled AND score>=35;
 INSERT INTO private.auth_login_events(
  source_key,login_key,client_ip,user_agent,risk_score,result)
 VALUES(p_source_key,p_login_key,safe_ip,left(coalesce(p_user_agent,''),300),
  score,CASE WHEN rate_limited THEN 'rate_limited'
  WHEN requirement THEN 'challenge_required' ELSE 'preflight' END)
 RETURNING id INTO event_id;
 RETURN jsonb_build_object('event_id',event_id,'risk_score',score,
  'rate_limited',rate_limited,'turnstile_required',requirement,
  'retry_after',CASE WHEN rate_limited THEN
   greatest(1,ceil(extract(epoch from bucket+interval '5 minutes'-now()))::int)
   ELSE 0 END);
END $function$;

CREATE OR REPLACE FUNCTION public.crm_auth_finish(p_event_id bigint, p_source_key text, p_result text, p_account_id uuid DEFAULT NULL::uuid, p_turnstile_verified boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF p_result NOT IN ('success','invalid_credentials','locked','disabled',
  'challenge_required','challenge_failed','rate_limited','error') THEN
  RAISE EXCEPTION 'Invalid auth event result' USING errcode='22023';
 END IF;
 UPDATE private.auth_login_events SET
  result=p_result,account_id=p_account_id,
  turnstile_verified=p_turnstile_verified
 WHERE id=p_event_id AND source_key=p_source_key;
 RETURN FOUND;
END $function$;

REVOKE ALL ON FUNCTION public.crm_auth_preflight(text,text,text,text,boolean) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.crm_auth_finish(bigint,text,text,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.crm_auth_preflight(text,text,text,text,boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.crm_auth_finish(bigint,text,text,uuid,boolean) TO service_role;

DO $schedule$
BEGIN
 IF EXISTS(SELECT 1 FROM pg_extension WHERE extname='pg_cron')
    AND NOT EXISTS(SELECT 1 FROM cron.job WHERE jobname='crm-auth-security-retention') THEN
  PERFORM cron.schedule('crm-auth-security-retention','21 4 * * *',
   $cmd$DELETE FROM private.auth_login_events WHERE created_at<now()-interval '30 days';
DELETE FROM private.auth_rate_buckets WHERE window_start<now()-interval '2 days';$cmd$);
 END IF;
END $schedule$;
