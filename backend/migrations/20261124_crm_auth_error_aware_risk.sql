-- Applied production migration: crm_auth_error_aware_risk_20261124.
-- Restrict Turnstile to suspicious *failed* credential attempts and abnormal
-- request volume rather than ordinary successful employee logins.
CREATE INDEX IF NOT EXISTS auth_login_events_login_recent_idx
 ON private.auth_login_events(login_key,created_at DESC);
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
 source_failures integer := 0;
 paired_failures integer := 0;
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
 -- Prior authentication failures, not normal successful logins, are the
 -- main signal for an interactive challenge.
 SELECT count(*) INTO source_failures FROM private.auth_login_events e
 WHERE e.source_key=p_source_key AND e.created_at>=now()-interval '10 minutes'
   AND e.result IN ('invalid_credentials','locked','challenge_failed');
 SELECT count(*) INTO paired_failures FROM private.auth_login_events e
 WHERE e.login_key=p_login_key AND e.created_at>=now()-interval '10 minutes'
   AND e.result IN ('invalid_credentials','locked','challenge_failed');
 score:=score
    + CASE WHEN source_count>=35 THEN 35 WHEN source_count>=15 THEN 20 ELSE 0 END
    + CASE WHEN paired_count>=8 THEN 25 ELSE 0 END
    + CASE WHEN source_failures>=6 THEN 35 WHEN source_failures>=3 THEN 20 ELSE 0 END
    + CASE WHEN paired_failures>=2 THEN 45 ELSE 0 END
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
