-- Correlate independently loaded request projections with the configuration
-- revision already returned by request detail. Existing ACL checks, locks,
-- permissions and mutation signatures remain unchanged.
DO $migration$
DECLARE def text; anchor text;
BEGIN
 SELECT pg_get_functiondef('public.local_crm_request_fields(text,uuid)'::regprocedure) INTO STRICT def;
 anchor:=$old$RETURN jsonb_build_object('revision',q.revision::text,'items',$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected field projection'; END IF;
 EXECUTE replace(def,anchor,$new$RETURN jsonb_build_object('revision',q.revision::text,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),'items',$new$);
 SELECT pg_get_functiondef('private.crm_request_participant_page(text,uuid,integer,integer,uuid,uuid)'::regprocedure) INTO STRICT def;
 anchor:=$old$'revision',q.revision::text,'editable',coalesce(v_edit,false)$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected participant projection'; END IF;
 EXECUTE replace(def,anchor,$new$'revision',q.revision::text,'access_revision',(SELECT revision::text FROM private.e1_admin_state WHERE singleton),'editable',coalesce(v_edit,false)$new$);
 SELECT pg_get_functiondef('public.local_crm_board_move_options(text,uuid,uuid,uuid,bigint)'::regprocedure) INTO STRICT def;
 anchor:=$old$'revision',v_detail->>'revision','source_column_id',p_source$old$;
 IF (length(def)-length(replace(def,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'Unexpected move projection'; END IF;
 EXECUTE replace(def,anchor,$new$'revision',v_detail->>'revision','access_revision',v_detail->>'access_revision','source_column_id',p_source$new$);
END;
$migration$;
