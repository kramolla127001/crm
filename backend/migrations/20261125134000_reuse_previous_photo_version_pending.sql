-- Reusing an earlier photo version creates a NEW stored version.
-- Allow only pending or rejected creator/design slots in their rework stages.
-- Approved images remain immutable; existing role and task owner checks remain.
DO $patch$
DECLARE
 fn_name text;
 source text;
 revised text;
BEGIN
 FOREACH fn_name IN ARRAY ARRAY['asset_command','can_upload_asset'] LOOP
  SELECT pg_get_functiondef(p.oid) INTO source
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE p.proname=fn_name
    AND n.nspname=CASE WHEN fn_name='asset_command' THEN 'public' ELSE 'private' END;
  IF source IS NULL THEN
   RAISE EXCEPTION '% missing', fn_name;
  END IF;
  revised:=replace(source,
    't.status=''rework'' and s.review_state=''rejected''',
    't.status=''rework'' and s.review_state in (''pending'',''rejected'')');
  IF revised=source THEN
   RAISE EXCEPTION '%: creator rework policy changed',fn_name;
  END IF;
  source:=revised;
  revised:=replace(source,
    't.status=''design_rework'' and s.review_state=''rejected''',
    't.status=''design_rework'' and s.review_state in (''pending'',''rejected'')');
  IF revised=source THEN
   RAISE EXCEPTION '%: design rework policy changed',fn_name;
  END IF;
  EXECUTE revised;
 END LOOP;
END;
$patch$;