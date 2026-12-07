BEGIN;
-- Canonical request creation receipts. No seed data or grants.
-- Keep receipts for the lifetime of the request; do not silently expire keys.
CREATE TABLE private.crm_request_creation_keys (
 actor_id uuid NOT NULL REFERENCES public.profiles(id),
 operation_id uuid NOT NULL,
 payload_digest bytea NOT NULL CHECK(octet_length(payload_digest)=32),
 request_id uuid UNIQUE REFERENCES private.crm_requests(id),
 receipt jsonb,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(actor_id,operation_id),
 CHECK((request_id IS NULL)=(receipt IS NULL))
);
ALTER TABLE private.crm_request_creation_keys ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.crm_request_creation_keys FROM PUBLIC,anon,authenticated,service_role;

CREATE FUNCTION public.local_crm_request_create_once(p_token text,p_operation_id uuid,p_process uuid,p_department uuid,p_team uuid,p_title text,p_description text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_digest bytea; v_existing private.crm_request_creation_keys%ROWTYPE; v_result jsonb;
BEGIN
 PERFORM 1 FROM private.e1_admin_state WHERE singleton FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Authorization not configured' USING errcode='42501'; END IF;
 v_actor:=private.local_actor(p_token);
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF p_operation_id IS NULL OR p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 1 AND 200
 OR p_description IS NULL OR length(p_description)>20000 THEN
  RAISE EXCEPTION 'Invalid creation operation' USING errcode='22023';
 END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team)
 THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 v_digest:=extensions.digest(jsonb_build_array(p_process,p_department,p_team,btrim(p_title),p_description)::text,'sha256');
 -- Unique constraint serializes identical actor/key submissions, including
 -- concurrent transactions. An exception rolls back both receipt and request.
 INSERT INTO private.crm_request_creation_keys(actor_id,operation_id,payload_digest)
 VALUES(v_actor,p_operation_id,v_digest) ON CONFLICT(actor_id,operation_id) DO NOTHING;
 SELECT * INTO STRICT v_existing FROM private.crm_request_creation_keys
 WHERE actor_id=v_actor AND operation_id=p_operation_id FOR UPDATE;
 IF v_existing.payload_digest IS DISTINCT FROM v_digest
 THEN RAISE EXCEPTION 'Creation operation payload mismatch' USING errcode='22023'; END IF;
 IF v_existing.receipt IS NOT NULL THEN
  RETURN v_existing.receipt||jsonb_build_object('replayed',true);
 END IF;
 v_result:=public.local_crm_request_create(p_token,p_process,p_department,p_team,p_title,p_description);
 UPDATE private.crm_request_creation_keys SET request_id=(v_result->>'id')::uuid,receipt=v_result
 WHERE actor_id=v_actor AND operation_id=p_operation_id;
 RETURN v_result||jsonb_build_object('replayed',false);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_request_create_once(text,uuid,uuid,uuid,uuid,text,text) TO service_role;
-- Old function is now an internal implementation detail. It remains callable
-- by the definer, but not the gateway or any client role.
REVOKE ALL ON FUNCTION public.local_crm_request_create(text,uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;

COMMIT;