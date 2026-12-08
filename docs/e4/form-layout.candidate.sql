-- E4.4a: presentation metadata only, pinned to immutable process versions.
-- No ACL changes and no independent presentation path to hidden values.
ALTER TABLE private.crm_field_definitions
 ADD COLUMN help_text text NOT NULL DEFAULT '' CHECK(length(help_text)<=1000),
 ADD COLUMN detail_section text NOT NULL DEFAULT '' CHECK(length(detail_section)<=120 AND detail_section=btrim(detail_section)),
 ADD COLUMN create_section text CHECK(create_section IS NULL OR (length(create_section)<=120 AND create_section=btrim(create_section))),
 ADD COLUMN create_position integer CHECK(create_position BETWEEN 0 AND 9999);

CREATE OR REPLACE FUNCTION private.crm_field_config_snapshot(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $f$
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'required_at_create',f.required_at_create,'help_text',f.help_text,'detail_section',f.detail_section,'create_section',f.create_section,'create_position',f.create_position,
 'view_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'stage_access',coalesce((SELECT jsonb_agg(jsonb_build_object('stage_id',a.stage_id,'role_slug',a.role_slug,'mode',a.access_mode) ORDER BY a.stage_id,a.role_slug) FROM private.crm_field_stage_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key),'[]'::jsonb),
 'edit_roles',coalesce((SELECT jsonb_agg(a.role_slug ORDER BY a.role_slug) FROM private.crm_field_role_access a WHERE a.version_id=f.version_id AND a.field_key=f.field_key AND a.can_edit),'[]'::jsonb)) ORDER BY f.position),'[]'::jsonb)
 FROM private.crm_field_definitions f WHERE f.version_id=p_version
$f$;

CREATE OR REPLACE FUNCTION private.crm_field_config_replace(p_version uuid,p_fields jsonb)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=''
AS $f$
DECLARE f jsonb; o jsonb; r jsonb; a jsonb; pos integer:=0; v_key text; v_kind text;
BEGIN
 IF jsonb_typeof(p_fields) IS DISTINCT FROM 'array' OR jsonb_array_length(p_fields)>100 THEN RAISE EXCEPTION 'Invalid custom field definition list' USING errcode='22023'; END IF;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR (f-ARRAY['key','label','kind','options','view_roles','edit_roles','required_at_create','stage_access','help_text','detail_section','create_section','create_position'])<>'{}'::jsonb
  OR jsonb_typeof(f->'key') IS DISTINCT FROM 'string' OR f->>'key' !~ '^[a-z][a-z0-9_]{0,62}$'
  OR jsonb_typeof(f->'label') IS DISTINCT FROM 'string' OR length(btrim(f->>'label')) NOT BETWEEN 1 AND 120
  OR jsonb_typeof(f->'kind') IS DISTINCT FROM 'string' OR f->>'kind' NOT IN ('text','multiline','integer','decimal','boolean','date','select')
  OR (f ? 'required_at_create' AND jsonb_typeof(f->'required_at_create') IS DISTINCT FROM 'boolean')
  OR (f ? 'help_text' AND (jsonb_typeof(f->'help_text') IS DISTINCT FROM 'string' OR length(f->>'help_text')>1000))
  OR (f ? 'detail_section' AND (jsonb_typeof(f->'detail_section') IS DISTINCT FROM 'string' OR length(btrim(f->>'detail_section'))>120))
  OR (f ? 'create_section' AND f->'create_section'<>'null'::jsonb AND (jsonb_typeof(f->'create_section') IS DISTINCT FROM 'string' OR length(btrim(f->>'create_section'))>120))
  OR (f ? 'create_position' AND f->'create_position'<>'null'::jsonb AND (jsonb_typeof(f->'create_position') IS DISTINCT FROM 'number' OR (f->>'create_position') !~ '^(0|[1-9][0-9]{0,3})
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  IF f ? 'stage_access' THEN
   IF jsonb_typeof(f->'stage_access') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   IF jsonb_array_length(f->'stage_access')>8192 OR jsonb_array_length(f->'stage_access')<>(SELECT count(DISTINCT (x->>'stage_id',x->>'role_slug')) FROM jsonb_array_elements(f->'stage_access') x) THEN RAISE EXCEPTION 'Duplicate or excessive stage field access' USING errcode='22023'; END IF;
   FOR a IN SELECT value FROM jsonb_array_elements(f->'stage_access') LOOP
    IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR (a-ARRAY['stage_id','role_slug','mode'])<>'{}'::jsonb
      OR jsonb_typeof(a->'stage_id') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'role_slug') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('hidden','read','edit')
      OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=a->>'stage_id')
      OR NOT EXISTS(SELECT 1 FROM public.app_roles ar WHERE ar.slug=a->>'role_slug' AND ar.active AND NOT ar.is_system)
    THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   END LOOP;
  END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options,required_at_create,help_text,detail_section,create_section,create_position) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options',coalesce((f->>'required_at_create')::boolean,false),coalesce(f->>'help_text',''),btrim(coalesce(f->>'detail_section','')),btrim(f->>'create_section'),(f->>'create_position')::integer);
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  INSERT INTO private.crm_field_stage_access(version_id,field_key,stage_id,role_slug,access_mode)
  SELECT p_version,v_key,(x->>'stage_id')::uuid,x->>'role_slug',x->>'mode' FROM jsonb_array_elements(coalesce(f->'stage_access','[]'::jsonb)) x;
  pos:=pos+1;
 END LOOP;
END;
$f$;))
  OR jsonb_typeof(f->'options') IS DISTINCT FROM 'array'
  OR jsonb_typeof(f->'view_roles') IS DISTINCT FROM 'array' OR jsonb_typeof(f->'edit_roles') IS DISTINCT FROM 'array'
  THEN RAISE EXCEPTION 'Invalid custom field definition' USING errcode='22023'; END IF;
  IF jsonb_array_length(f->'options')>100 OR jsonb_array_length(f->'view_roles')>256 OR jsonb_array_length(f->'edit_roles')>256
  OR (f->>'kind'='select' AND jsonb_array_length(f->'options')=0)
  OR (f->>'kind'<>'select' AND f->'options'<>'[]'::jsonb)
  THEN RAISE EXCEPTION 'Invalid field options or roles' USING errcode='22023'; END IF;
  FOR o IN SELECT value FROM jsonb_array_elements(f->'options') LOOP
   IF jsonb_typeof(o) IS DISTINCT FROM 'object' OR (o-ARRAY['id','label'])<>'{}'::jsonb
    OR jsonb_typeof(o->'id') IS DISTINCT FROM 'string' OR o->>'id' !~ '^[a-z][a-z0-9_]{0,62}$'
    OR jsonb_typeof(o->'label') IS DISTINCT FROM 'string' OR length(btrim(o->>'label')) NOT BETWEEN 1 AND 120
   THEN RAISE EXCEPTION 'Invalid field option' USING errcode='22023'; END IF;
  END LOOP;
  IF jsonb_array_length(f->'options')<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(f->'options') x)
   OR jsonb_array_length(f->'view_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'view_roles') x)
   OR jsonb_array_length(f->'edit_roles')<>(SELECT count(DISTINCT x) FROM jsonb_array_elements(f->'edit_roles') x)
   OR NOT ((f->'view_roles') @> (f->'edit_roles'))
  THEN RAISE EXCEPTION 'Duplicate field option or invalid role selection' USING errcode='22023'; END IF;
  IF f ? 'stage_access' THEN
   IF jsonb_typeof(f->'stage_access') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   IF jsonb_array_length(f->'stage_access')>8192 OR jsonb_array_length(f->'stage_access')<>(SELECT count(DISTINCT (x->>'stage_id',x->>'role_slug')) FROM jsonb_array_elements(f->'stage_access') x) THEN RAISE EXCEPTION 'Duplicate or excessive stage field access' USING errcode='22023'; END IF;
   FOR a IN SELECT value FROM jsonb_array_elements(f->'stage_access') LOOP
    IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR (a-ARRAY['stage_id','role_slug','mode'])<>'{}'::jsonb
      OR jsonb_typeof(a->'stage_id') IS DISTINCT FROM 'string' OR jsonb_typeof(a->'role_slug') IS DISTINCT FROM 'string'
      OR jsonb_typeof(a->'mode') IS DISTINCT FROM 'string' OR a->>'mode' NOT IN ('hidden','read','edit')
      OR NOT EXISTS(SELECT 1 FROM private.crm_process_stages s WHERE s.version_id=p_version AND s.id::text=a->>'stage_id')
      OR NOT EXISTS(SELECT 1 FROM public.app_roles ar WHERE ar.slug=a->>'role_slug' AND ar.active AND NOT ar.is_system)
    THEN RAISE EXCEPTION 'Invalid stage field access' USING errcode='22023'; END IF;
   END LOOP;
  END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(f->'view_roles') LOOP
   IF jsonb_typeof(r) IS DISTINCT FROM 'string' OR NOT EXISTS(SELECT 1 FROM public.app_roles WHERE slug=r#>>'{}' AND active AND NOT is_system)
   THEN RAISE EXCEPTION 'Invalid field role' USING errcode='22023'; END IF;
  END LOOP;
 END LOOP;
 IF jsonb_array_length(p_fields)<>(SELECT count(DISTINCT x->>'key') FROM jsonb_array_elements(p_fields) x) THEN RAISE EXCEPTION 'Duplicate field key' USING errcode='22023'; END IF;
 DELETE FROM private.crm_field_role_access WHERE version_id=p_version;
 DELETE FROM private.crm_field_definitions WHERE version_id=p_version;
 FOR f IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
  v_key:=f->>'key';v_kind:=f->>'kind';
  INSERT INTO private.crm_field_definitions(version_id,field_key,label,kind,position,options,required_at_create) VALUES(p_version,v_key,btrim(f->>'label'),v_kind,pos,f->'options',coalesce((f->>'required_at_create')::boolean,false));
  INSERT INTO private.crm_field_role_access(version_id,field_key,role_slug,can_edit)
  SELECT p_version,v_key,x,((f->'edit_roles') ? x) FROM jsonb_array_elements_text(f->'view_roles') x;
  INSERT INTO private.crm_field_stage_access(version_id,field_key,stage_id,role_slug,access_mode)
  SELECT p_version,v_key,(x->>'stage_id')::uuid,x->>'role_slug',x->>'mode' FROM jsonb_array_elements(coalesce(f->'stage_access','[]'::jsonb)) x;
  pos:=pos+1;
 END LOOP;
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_fields(p_token text,p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; q private.crm_requests%ROWTYPE; role_id text; editable boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 SELECT * INTO q FROM private.crm_requests WHERE id=p_request;
 IF NOT FOUND OR NOT private.crm_has_request_permission(p_token,'tasks.view_details',p_request) THEN RAISE EXCEPTION 'Request access denied' USING errcode='42501'; END IF;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 editable:=private.crm_has_request_permission(p_token,'requests.edit_fields',p_request) AND EXISTS(SELECT 1 FROM private.crm_process_stages s JOIN private.crm_process_versions v ON v.id=s.version_id WHERE s.id=q.stage_id AND v.id=q.version_id AND v.published_at IS NOT NULL AND NOT s.is_terminal);
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',f.field_key,'label',f.label,'kind',f.kind,'options',f.options,'help_text',f.help_text,'section',f.detail_section,'value',x.value,'editable',editable AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)='edit') ORDER BY f.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions f
 LEFT JOIN private.crm_request_field_values x ON x.request_id=q.id AND x.version_id=f.version_id AND x.field_key=f.field_key WHERE f.version_id=q.version_id AND private.crm_effective_field_access(f.version_id,q.stage_id,f.field_key,role_id)<>'hidden';
 RETURN jsonb_build_object('revision',q.revision::text,'items',items);
END;
$f$;

CREATE OR REPLACE FUNCTION public.local_crm_request_create_field_options(p_token text,p_process uuid,p_department uuid,p_team uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $f$
DECLARE actor uuid; v_version uuid; v_stage uuid; role_id text; v_can_edit boolean; blocked boolean; items jsonb;
BEGIN
 actor:=private.local_actor(p_token);
 IF actor IS NULL THEN RAISE EXCEPTION 'Session expired' USING errcode='28000'; END IF;
 IF NOT private.crm_may_create_request(p_token,p_process,p_department,p_team) THEN RAISE EXCEPTION 'Request creation denied' USING errcode='42501'; END IF;
 SELECT id INTO v_version FROM private.crm_process_versions WHERE process_id=p_process AND published_at IS NOT NULL ORDER BY version_no DESC LIMIT 1;
 IF v_version IS NULL OR NOT private.crm_validate_process_graph(v_version) THEN RAISE EXCEPTION 'Process not ready' USING errcode='55000'; END IF;
 SELECT id INTO STRICT v_stage FROM private.crm_process_stages WHERE version_id=v_version AND is_initial;
 SELECT role INTO role_id FROM public.profiles WHERE id=actor;
 v_can_edit:=private.crm_has_prospective_request_permission(p_token,'tasks.view_details',p_process,p_department,p_team)
 AND private.crm_has_prospective_request_permission(p_token,'requests.edit_fields',p_process,p_department,p_team);
 SELECT EXISTS(SELECT 1 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND d.required_at_create AND
 (NOT v_can_edit OR private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)<>'edit')) INTO blocked;
 SELECT coalesce(jsonb_agg(jsonb_build_object('key',d.field_key,'label',d.label,'kind',d.kind,'options',d.options,'help_text',d.help_text,'section',coalesce(d.create_section,d.detail_section),'required',d.required_at_create,'editable',true,'value',NULL) ORDER BY coalesce(d.create_position,d.position),d.position),'[]'::jsonb) INTO items
 FROM private.crm_field_definitions d WHERE d.version_id=v_version AND v_can_edit AND private.crm_effective_field_access(d.version_id,v_stage,d.field_key,role_id)='edit';
 RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,'items',items);
END;
$f$;
