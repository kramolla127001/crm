-- Retire the obsolete role-based board/transition and single-audience ACL
-- configuration APIs. Display preferences and global role grants are unaffected.
-- Only empty legacy arrays may accompany graph/board writes.
-- Existing owner authority and request business conditions remain unchanged.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 IF EXISTS(SELECT 1 FROM private.crm_transition_role_grants)
 OR EXISTS(SELECT 1 FROM private.crm_board_role_grants)
 OR EXISTS(SELECT 1 FROM private.crm_board_audience)
 THEN RAISE EXCEPTION 'Unexpected legacy ACL data; explicit review required'; END IF;

 SELECT pg_get_functiondef('public.local_crm_process_draft_save(text,bigint,uuid,uuid,text,jsonb)'::regprocedure) INTO STRICT def;
 anchor:='IF jsonb_array_length(v_e->''allowed_roles'')>256 THEN RAISE EXCEPTION ''Too many roles'' USING errcode=''22023''; END IF;';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected draft role validation'; END IF;
 EXECUTE replace(def,anchor,'IF jsonb_array_length(v_e->''allowed_roles'')<>0 THEN RAISE EXCEPTION ''Transition access is configured only in board ACL'' USING errcode=''22023''; END IF;');

 SELECT pg_get_functiondef('public.local_crm_board_save(text,bigint,uuid,text,boolean,jsonb,text[])'::regprocedure) INTO STRICT def;
 anchor:='OR p_roles IS NULL OR cardinality(p_roles)>256 OR array_position(p_roles,NULL) IS NOT NULL';
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected board role validation'; END IF;
 EXECUTE replace(def,anchor,'OR p_roles IS NULL OR cardinality(p_roles)<>0 OR array_position(p_roles,NULL) IS NOT NULL');
END;
$migration$;

-- No application caller can invoke retired endpoints. Definitions are retained
-- for dependency/history purposes; they are not an alternate supported API.
REVOKE EXECUTE ON FUNCTION public.local_crm_transition_access_set(text,bigint,uuid,uuid,uuid,text[]),
 public.local_crm_board_audience(text,uuid),
 public.local_crm_board_audience_set(text,uuid,bigint,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role;

-- These guards prevent accidental future writes through any retained internal
-- path, without deleting historical migration definitions or modifying data.
CREATE FUNCTION private.crm_reject_retired_board_acl_write()
RETURNS trigger LANGUAGE plpgsql SET search_path=''
AS $f$
BEGIN
 RAISE EXCEPTION 'Retired board access configuration; use personal board ACL' USING errcode='42501';
END;
$f$;
REVOKE ALL ON FUNCTION private.crm_reject_retired_board_acl_write() FROM PUBLIC,anon,authenticated,service_role;

CREATE TRIGGER crm_retired_transition_roles_no_write BEFORE INSERT OR UPDATE
 ON private.crm_transition_role_grants FOR EACH ROW EXECUTE FUNCTION private.crm_reject_retired_board_acl_write();
CREATE TRIGGER crm_retired_board_roles_no_write BEFORE INSERT OR UPDATE
 ON private.crm_board_role_grants FOR EACH ROW EXECUTE FUNCTION private.crm_reject_retired_board_acl_write();
CREATE TRIGGER crm_retired_board_audience_no_write BEFORE INSERT OR UPDATE
 ON private.crm_board_audience FOR EACH ROW EXECUTE FUNCTION private.crm_reject_retired_board_acl_write();
