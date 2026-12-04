-- Increase the active slots allowed per material kind in existing task galleries.
-- Keep task creation draft and stage comment caps at 15; file size remains 15 MiB.
-- Replace only the two matched literals in the deployed asset_command function.
DO $migration$
DECLARE
  ddl text;
  prior_count integer;
  message_count integer;
  old_guard constant text := ')>=15 then';
  new_guard constant text := ')>=20 then';
  old_message constant text := 'Нельзя прикрепить более 15 фотографий в одну группу';
  new_message constant text := 'Нельзя прикрепить более 20 фотографий в одну группу';
BEGIN
  SELECT pg_get_functiondef('public.asset_command(uuid,text,jsonb)'::regprocedure) INTO ddl;
  prior_count := (length(ddl)-length(replace(ddl,old_guard,'')))/length(old_guard);
  message_count := (length(ddl)-length(replace(ddl,old_message,'')))/length(old_message);
  IF prior_count=0 AND message_count=0 AND
     position(new_guard in ddl)>0 AND position(new_message in ddl)>0 THEN
    RETURN; -- Idempotent if already applied.
  END IF;
  IF prior_count<>1 OR message_count<>1 THEN
    RAISE EXCEPTION 'Unexpected asset_command photo limit; inspect function before changing it';
  END IF;
  EXECUTE replace(replace(ddl,old_guard,new_guard),old_message,new_message);
END
$migration$;
