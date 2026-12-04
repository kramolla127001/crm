-- Remove the retired challenge-era RPC signatures and database fields.
-- Keep account lockouts, HMAC audit rows and per-login throttling.
UPDATE private.auth_login_events SET result='preflight'
 WHERE result='challenge_required';
UPDATE private.auth_login_events SET result='error'
 WHERE result='challenge_failed';

ALTER TABLE private.auth_login_events DROP CONSTRAINT IF EXISTS auth_login_events_result_check;
ALTER TABLE private.auth_login_events ADD CONSTRAINT auth_login_events_result_check
 CHECK (result IN ('preflight','success','invalid_credentials','locked',
                   'disabled','rate_limited','error'));
ALTER TABLE private.auth_login_events DROP COLUMN IF EXISTS turnstile_verified;

DROP FUNCTION IF EXISTS public.crm_auth_preflight(text,text,text,text,boolean);
DROP FUNCTION IF EXISTS public.crm_auth_finish(bigint,text,text,uuid,boolean);
