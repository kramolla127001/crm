-- Add the identity mirror to the owner-only profile snapshot and compare it
-- before reconciliation. No employee data is changed by this migration.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_employee_profile_get(text,uuid)'::regprocedure) INTO STRICT def;
 anchor:=$old$DECLARE v_actor uuid; v_revision bigint; v_values jsonb; v_protected boolean;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected profile declaration'; END IF;
 def:=replace(def,anchor,$new$DECLARE v_actor uuid; v_revision bigint; v_values jsonb; v_mirror jsonb; v_protected boolean;$new$);
 anchor:=$old$'telegram_id',u.telegram_id,'scroll_mode',p.kanban_scroll_mode),p.role='superuser'
 INTO v_values,v_protected$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected profile projection'; END IF;
 def:=replace(def,anchor,$new$'telegram_id',u.telegram_id,'scroll_mode',p.kanban_scroll_mode),
 jsonb_build_object('name',p.full_name,'telegram',p.telegram,'telegram_id',p.telegram_id),p.role='superuser'
 INTO v_values,v_mirror,v_protected$new$);
 anchor:=$old$'configuration_revision',v_revision::text,'values',v_values);$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected profile result'; END IF;
 EXECUTE replace(def,anchor,$new$'configuration_revision',v_revision::text,'values',v_values,'profile_mirror',v_mirror,
 'synchronized',v_mirror=(v_values-ARRAY['login','scroll_mode']::text[]));$new$);

 SELECT pg_get_functiondef('public.local_crm_employee_profile_set(text,bigint,uuid,jsonb,text,text,text,text,text)'::regprocedure) INTO STRICT def;
 anchor:=$old$IF p_expected IS DISTINCT FROM v_old THEN RAISE EXCEPTION 'Employee profile revision conflict' USING errcode='40001'; END IF;$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected profile compare'; END IF;
 EXECUTE replace(def,anchor,$new$IF p_expected->'values' IS DISTINCT FROM v_old
 OR p_expected->'profile_mirror' IS DISTINCT FROM jsonb_build_object('name',v_p.full_name,'telegram',v_p.telegram,'telegram_id',v_p.telegram_id)
 THEN RAISE EXCEPTION 'Employee profile revision conflict' USING errcode='40001'; END IF;$new$);
END;
$migration$;
