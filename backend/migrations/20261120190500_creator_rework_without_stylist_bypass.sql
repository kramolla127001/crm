-- Applied to Supabase project oyrpoxnmprwomcbkjgfv on 2026-11-20.
-- Remove the stylist-bypass explanation ONLY for normal reject_ai.
-- Written rework reason, AI approval, and manual status-change policy stay intact.
-- This is an audited snapshot of the applied production change.

DO $creator_rework_bypass$
DECLARE
  definition text;
  original_guard constant text := '(t.status=''review'' and p_action in (''approve_ai'',''reject_ai'',''change_status''))';
  updated_guard constant text := '(t.status=''review'' and p_action in (''approve_ai'',''change_status''))';
BEGIN
  SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
    INTO definition;
  IF definition IS NULL OR strpos(definition, original_guard) = 0 THEN
    RAISE EXCEPTION 'Expected task_transition stylist-bypass guard not found';
  END IF;
  IF strpos(definition, 'when ''reject_ai'' then') = 0
     OR strpos(definition, 'if reason is null then raise exception ''Rejection reason required''; end if;') = 0 THEN
    RAISE EXCEPTION 'The mandatory creator-rework reason guard was changed';
  END IF;
  EXECUTE replace(definition, original_guard, updated_guard);
END
$creator_rework_bypass$;
