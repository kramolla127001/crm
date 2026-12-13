-- Correlate creation options, initial fields and responsible candidates.
-- STABLE functions use the same statement snapshot for configuration revision
-- and all their existing permission checks. No change to mutation authority.
DO $migration$
DECLARE sig text; def text; anchor text; replacement text;
BEGIN
 FOREACH sig IN ARRAY ARRAY[
 'public.local_crm_request_create_options(text,integer,integer)',
 'public.local_crm_board_request_create_options(text,uuid,integer,integer)'
 ] LOOP
  SELECT pg_get_functiondef(sig::regprocedure) INTO STRICT def;
  anchor:=$old$'team_id',q.team_id,'team_name',q.team_name)$old$;
  IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected option projection: %',sig; END IF;
  def:=replace(def,anchor,$new$'team_id',q.team_id,'team_name',q.team_name,'version_id',q.version_id)$new$);
  anchor:=$old$SELECT p.id process_id,p.name process_name,c.department_id,c.department_name,c.team_id,c.team_name$old$;
  IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected option version: %',sig; END IF;
  def:=replace(def,anchor,$new$SELECT p.id process_id,p.name process_name,c.department_id,c.department_name,c.team_id,c.team_name,v.id version_id$new$);
  anchor:=$old$RETURN jsonb_build_object('items',v_items,'next_offset',v_next);$old$;
  IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected options result: %',sig; END IF;
  EXECUTE replace(def,anchor,$new$RETURN jsonb_build_object('items',v_items,'next_offset',v_next,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton));$new$);
 END LOOP;
 FOREACH sig IN ARRAY ARRAY[
 'public.local_crm_request_create_field_options(text,uuid,uuid,uuid)',
 'public.local_crm_board_request_create_field_options(text,uuid,uuid,uuid,uuid)'
 ] LOOP
  SELECT pg_get_functiondef(sig::regprocedure) INTO STRICT def;
  anchor:=$old$RETURN jsonb_build_object('version_id',v_version,'blocked',blocked,$old$;
  IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected initial fields result: %',sig; END IF;
  EXECUTE replace(def,anchor,$new$RETURN jsonb_build_object('version_id',v_version,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),'blocked',blocked,$new$);
 END LOOP;
 FOREACH sig IN ARRAY ARRAY[
 'public.local_crm_request_create_responsible_options(text,uuid,uuid,uuid,integer,integer)',
 'public.local_crm_board_request_create_responsible_options(text,uuid,uuid,uuid,uuid,integer,integer)'
 ] LOOP
  SELECT pg_get_functiondef(sig::regprocedure) INTO STRICT def;
  anchor:=$old$RETURN jsonb_build_object('responsible_required',required,$old$;
  IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected initial candidates result: %',sig; END IF;
  EXECUTE replace(def,anchor,$new$RETURN jsonb_build_object('version_id',v_version,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),'responsible_required',required,$new$);
 END LOOP;
END;
$migration$;
