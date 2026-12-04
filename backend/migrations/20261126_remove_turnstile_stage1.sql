-- Replace challenge-based login with server-only audit and per-target-login throttling.
-- This first migration is additive: older gateway instances may finish in flight.
CREATE FUNCTION public.crm_auth_preflight_v2(
 p_source_key text, p_login_key text, p_user_agent text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
 bucket timestamptz := date_bin('5 minutes',now(),'2000-01-01 UTC'::timestamptz);
 login_attempts integer := 0;
 failed_logins integer := 0;
 event_id bigint;
 score integer := 0;
 limited boolean := false;
BEGIN
 IF p_source_key IS NULL OR p_source_key !~ '^[a-f0-9]{64}$'
  OR p_login_key IS NULL OR p_login_key !~ '^[a-f0-9]{64}$' THEN
  RAISE EXCEPTION 'Invalid security lookup key' USING errcode='22023';
 END IF;
 -- The normalized target login is the key, independent of sender IP or agent.
 INSERT INTO private.auth_rate_buckets(scope,key_digest,window_start,attempts)
 VALUES('source_login',p_login_key,bucket,1)
 ON CONFLICT(scope,key_digest,window_start)
 DO UPDATE SET attempts=private.auth_rate_buckets.attempts+1
 RETURNING attempts INTO login_attempts;

 SELECT count(*) INTO failed_logins FROM private.auth_login_events e
 WHERE e.login_key=p_login_key AND e.created_at>=now()-interval '10 minutes'
  AND e.result IN ('invalid_credentials','locked');

 score:=least(100,
  CASE WHEN login_attempts>=8 THEN 35 ELSE 0 END
  + CASE WHEN failed_logins>=6 THEN 45 WHEN failed_logins>=3 THEN 30 ELSE 0 END
  + CASE WHEN btrim(coalesce(p_user_agent,''))='' THEN 10 ELSE 0 END);
 limited:=login_attempts>12;

 INSERT INTO private.auth_login_events(source_key,login_key,user_agent,risk_score,result)
 VALUES(p_source_key,p_login_key,left(coalesce(p_user_agent,''),300),
  score,CASE WHEN limited THEN 'rate_limited' ELSE 'preflight' END)
 RETURNING id INTO event_id;

 RETURN jsonb_build_object('event_id',event_id,'rate_limited',limited,
  'retry_after',CASE WHEN limited THEN
   greatest(1,ceil(extract(epoch from bucket+interval '5 minutes'-now()))::int)
   ELSE 0 END);
END
$function$;

CREATE FUNCTION public.crm_auth_finish_v2(
 p_event_id bigint, p_source_key text, p_result text, p_account_id uuid DEFAULT NULL
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF p_result NOT IN ('success','invalid_credentials','locked','disabled','rate_limited','error') THEN
  RAISE EXCEPTION 'Invalid auth event result' USING errcode='22023';
 END IF;
 UPDATE private.auth_login_events
  SET result=p_result,account_id=p_account_id
 WHERE id=p_event_id AND source_key=p_source_key;
 RETURN FOUND;
END
$function$;

REVOKE ALL ON FUNCTION public.crm_auth_preflight_v2(text,text,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.crm_auth_finish_v2(bigint,text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.crm_auth_preflight_v2(text,text,text) TO service_role;
GRANT EXECUTE ON FUNCTION public.crm_auth_finish_v2(bigint,text,text,uuid) TO service_role;