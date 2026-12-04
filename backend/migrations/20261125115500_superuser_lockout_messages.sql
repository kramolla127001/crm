-- Align backend lockout messages with Superuser and technician recovery.
DO $migration$
DECLARE definition text; revised text;
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO definition
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='local_identity'
  AND pg_get_function_identity_arguments(p.oid)='p_action text, p_data jsonb';
 IF definition IS NULL THEN RAISE EXCEPTION 'local_identity was not found'; END IF;
 revised:=replace(definition,
  'Обратитесь к техническому специалисту.',
  'Обратитесь к суперпользователю или техническому специалисту.');
 IF revised=definition THEN RAISE EXCEPTION 'Expected lockout text not found'; END IF;
 EXECUTE revised;
END;
$migration$;