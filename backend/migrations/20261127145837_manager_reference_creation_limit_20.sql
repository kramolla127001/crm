-- Raise the manager-reference attachment cap in new task drafts to 20.
-- Existing task galleries already allow 20; stage comments remain at 15.
-- Replace only the exact guards in the two live private procedures,
-- preserving their authorization, storage checks, and transactional behavior.
DO $migration$
DECLARE
  prepare_ddl text;
  commit_ddl text;
  old_message constant text := 'Нельзя прикрепить более 15 фотографий';
  new_message constant text := 'Нельзя прикрепить более 20 фотографий';
BEGIN
  SELECT pg_get_functiondef('private.task_draft_file_prepare(uuid,uuid,uuid,text,text)'::regprocedure)
    INTO prepare_ddl;
  IF position(')>=20 THEN' in prepare_ddl)>0
     AND position(new_message in prepare_ddl)>0 THEN
    NULL; -- Already upgraded.
  ELSIF position(')>=15 THEN' in prepare_ddl)>0
     AND position(old_message in prepare_ddl)>0 THEN
    EXECUTE replace(
      replace(prepare_ddl,')>=15 THEN',')>=20 THEN'),
      old_message,new_message
    );
  ELSE
    RAISE EXCEPTION 'Unexpected task draft prepare limit; abort migration';
  END IF;

  SELECT pg_get_functiondef('private.task_draft_commit(uuid,uuid,jsonb)'::regprocedure)
    INTO commit_ddl;
  IF position('total>20 OR' in commit_ddl)>0 THEN
    NULL; -- Already upgraded.
  ELSIF position('total>15 OR' in commit_ddl)>0 THEN
    EXECUTE replace(commit_ddl,'total>15 OR','total>20 OR');
  ELSE
    RAISE EXCEPTION 'Unexpected task draft commit limit; abort migration';
  END IF;
END
$migration$;
