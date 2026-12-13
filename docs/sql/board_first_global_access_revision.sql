-- Include the current configuration revision in the existing authenticated
-- profile projection. No new endpoint or grant is required.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_gateway(text,text,jsonb)'::regprocedure) INTO STRICT def;
 anchor:=$old$  return (select to_jsonb(p)||jsonb_build_object('login',u.login,
   'permissions',case when private.crm_acl_owner(uid) then '["*"]'::jsonb else$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1
 THEN RAISE EXCEPTION 'Unexpected authenticated profile projection'; END IF;
 EXECUTE replace(def,anchor,$new$  return (select to_jsonb(p)||jsonb_build_object('login',u.login,
   'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),
   'permissions',case when private.crm_acl_owner(uid) then '["*"]'::jsonb else$new$);
END;
$migration$;
