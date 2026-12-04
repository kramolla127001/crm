-- Already applied to CRM Supabase via migration
-- require_manual_rework_reason_in_task_transition.
-- Keep this guard for future database rebuilds. No task rows are changed.
DO $validate_rework_reason$
DECLARE definition text;
BEGIN
 definition := pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure);
 IF position('  if target_status=t.status then raise exception ''Заявка уже находится в выбранном статусе''; end if;
  -- A manual override into either rework stage must never bypass the written
  -- reason. Ordinary reject_ai / reject_design already enforce it separately.
  if target_status in (''rework'',''design_rework'')
     and nullif(btrim(p_payload->>''reason''),'''') is null then
   raise exception ''Укажите причину доработки'' using errcode=''22023'';
  end if;' in definition)>0 THEN
   RETURN;
 END IF;
 IF position('  if target_status=t.status then raise exception ''Заявка уже находится в выбранном статусе''; end if;' in definition)=0 THEN
   RAISE EXCEPTION 'Unexpected task_transition definition; no migration applied';
 END IF;
 definition := replace(definition, '  if target_status=t.status then raise exception ''Заявка уже находится в выбранном статусе''; end if;', '  if target_status=t.status then raise exception ''Заявка уже находится в выбранном статусе''; end if;
  -- A manual override into either rework stage must never bypass the written
  -- reason. Ordinary reject_ai / reject_design already enforce it separately.
  if target_status in (''rework'',''design_rework'')
     and nullif(btrim(p_payload->>''reason''),'''') is null then
   raise exception ''Укажите причину доработки'' using errcode=''22023'';
  end if;');
 EXECUTE definition;
END
$validate_rework_reason$;
