BEGIN;
-- Create a configurable role without activating legacy roles or granting rights.
-- The owner guard and global revision serialize configuration changes.
CREATE FUNCTION public.local_crm_role_create(p_token text,p_expected_revision bigint,p_name text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $f$
DECLARE v_actor uuid; v_slug text; v_name text; v_revision bigint;
BEGIN
 v_actor:=private.e1_admin_guard(p_token,p_expected_revision);
 v_name:=btrim(p_name);
 IF v_name IS NULL OR length(v_name) NOT BETWEEN 2 AND 80 THEN
  RAISE EXCEPTION 'Invalid role name' USING errcode='22023';
 END IF;
 IF EXISTS(SELECT 1 FROM public.app_roles WHERE NOT is_system AND lower(btrim(name))=lower(v_name)) THEN
  RAISE EXCEPTION 'Role name already exists' USING errcode='23505';
 END IF;
 v_slug:='custom_'||replace(gen_random_uuid()::text,'-','');
 INSERT INTO public.app_roles(slug,name,is_system,active) VALUES(v_slug,v_name,false,true);
 v_revision:=private.e1_admin_record(v_actor,'role.create',v_slug,'null'::jsonb,
  jsonb_build_object('slug',v_slug,'name',v_name,'active',true,'is_system',false));
 RETURN jsonb_build_object('role',jsonb_build_object('slug',v_slug,'name',v_name),
  'configuration_revision',v_revision::text);
END;
$f$;
REVOKE ALL ON FUNCTION public.local_crm_role_create(text,bigint,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.local_crm_role_create(text,bigint,text) TO service_role;

COMMIT;