-- Stylist references may be uploaded only while the task is actually
-- in styling.active. The queued styling stage is read-only for photos,
-- including for Superusers with workflow.override.
-- Keep all existing permission checks and storage safety validation.
--
-- This migration intentionally modifies only the relevant predicate of two
-- existing security-definer functions. Assert the exact expected count so a
-- future rewrite of those functions fails safely rather than weakening RBAC.
DO $migration$
DECLARE
  definition text;
  original_guard constant text := 'and t.status=''stylist''';
  new_guard constant text :=
    'and t.status=''stylist'' and t.workflow_stage_id=''styling.active''';
  matches integer;
BEGIN
  SELECT pg_get_functiondef('public.asset_command(uuid,text,jsonb)'::regprocedure)
    INTO definition;
  IF definition IS NULL THEN
    RAISE EXCEPTION 'asset_command function not found';
  END IF;
  IF position(new_guard IN definition) > 0 THEN
    matches := (length(definition)-length(replace(definition,new_guard,'')))
       / length(new_guard);
    IF matches <> 2 THEN
      RAISE EXCEPTION 'Unexpected existing asset_command stage guard count: %',matches;
    END IF;
  ELSE
    matches := (length(definition)-length(replace(definition,original_guard,'')))
       / length(original_guard);
    IF matches <> 2 THEN
      RAISE EXCEPTION 'Unexpected asset_command stylist guard count: %',matches;
    END IF;
    EXECUTE replace(definition,original_guard,new_guard);
  END IF;

  SELECT pg_get_functiondef('private.can_upload_asset(text)'::regprocedure)
    INTO definition;
  IF definition IS NULL THEN
    RAISE EXCEPTION 'can_upload_asset function not found';
  END IF;
  IF position(new_guard IN definition) > 0 THEN
    matches := (length(definition)-length(replace(definition,new_guard,'')))
       / length(new_guard);
    IF matches <> 1 THEN
      RAISE EXCEPTION 'Unexpected existing can_upload_asset stage guard count: %',matches;
    END IF;
  ELSE
    matches := (length(definition)-length(replace(definition,original_guard,'')))
       / length(original_guard);
    IF matches <> 1 THEN
      RAISE EXCEPTION 'Unexpected can_upload_asset stylist guard count: %',matches;
    END IF;
    EXECUTE replace(definition,original_guard,new_guard);
  END IF;
END
$migration$;
