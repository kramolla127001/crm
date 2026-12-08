\ir admin-audit.candidate.sql
DO $test$
DECLARE rev bigint; actor uuid; v jsonb; first_cursor bigint; i integer;
BEGIN
 SELECT revision,owner_id INTO STRICT rev,actor FROM private.e1_admin_state WHERE singleton;
 -- Disposable fixture only: use the same revisioned recorder as owner writes.
 PERFORM private.e1_admin_record(actor,'role.rename','custom_fixture','{"password_hash":"SYNTHETIC_OLD_MARKER"}','{"token":"SYNTHETIC_NEW_MARKER"}');
 PERFORM private.e1_admin_record(actor,'unrecognized.future.action','SYNTHETIC_PRIVATE_SUBJECT','{}','{}');
 PERFORM private.e1_admin_record(actor,'role.rename','custom_fixture','{}','{}');
 rev:=rev+3;
 SET LOCAL ROLE service_role;
 v:=public.local_crm_admin_audit_list('fixture-token-3',NULL,2);
 IF v->>'configuration_revision' IS DISTINCT FROM rev::text OR jsonb_array_length(v->'items')<>2 OR v#>>'{items,0,revision}' IS DISTINCT FROM rev::text OR v#>>'{items,1,revision}' IS DISTINCT FROM (rev-1)::text OR v->>'next_before_revision' IS DISTINCT FROM (rev-1)::text THEN RAISE EXCEPTION 'Audit page ordering or cursor';END IF;
 IF v#>>'{items,0,subject}' IS DISTINCT FROM 'custom_fixture' OR v#>'{items,1,subject}' IS DISTINCT FROM 'null'::jsonb OR v::text LIKE '%SYNTHETIC_PRIVATE_SUBJECT%' THEN RAISE EXCEPTION 'Audit subject projection';END IF;
 first_cursor:=(v->>'next_before_revision')::bigint;
 v:=public.local_crm_admin_audit_list('fixture-token-3',first_cursor,1);
 IF v#>>'{items,0,revision}' IS DISTINCT FROM (rev-2)::text OR v::text LIKE '%SYNTHETIC_OLD_MARKER%' OR v::text LIKE '%SYNTHETIC_NEW_MARKER%' OR (v#>'{items,0}') ?| ARRAY['previous','current_value','actor_id'] THEN RAISE EXCEPTION 'Audit raw snapshot disclosure';END IF;
 v:=public.local_crm_admin_audit_list('fixture-token-3',1,50);
 IF v->'items'<>'[]'::jsonb OR v->'next_before_revision'<>'null'::jsonb THEN RAISE EXCEPTION 'Empty page';END IF;
 BEGIN PERFORM public.local_crm_admin_audit_list('fixture-token-1',NULL,50);RAISE EXCEPTION 'Nonowner audit access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_admin_audit_list('invalid',NULL,50);RAISE EXCEPTION 'Invalid session audit access';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 BEGIN PERFORM public.local_crm_admin_audit_list('fixture-token-3',0,50);RAISE EXCEPTION 'Invalid cursor accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 BEGIN PERFORM public.local_crm_admin_audit_list('fixture-token-3',NULL,101);RAISE EXCEPTION 'Invalid page limit accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 RESET ROLE;
 IF (SELECT revision FROM private.e1_admin_state WHERE singleton)<>rev THEN RAISE EXCEPTION 'Read changed configuration revision';END IF;
 IF has_function_privilege('anon','public.local_crm_admin_audit_list(text,bigint,integer)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_admin_audit_list(text,bigint,integer)','EXECUTE') OR has_table_privilege('service_role','private.e1_admin_audit','SELECT,INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Audit ACL';END IF;
END $test$;
SELECT 'E5 audit metadata, cursor, bound owner, no raw snapshot and read-only assertions passed' AS result;
