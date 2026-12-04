-- Stylist review confirms the complete AI set only.
-- Restrict reject_ai in the existing task_transition body to managers.
-- Dynamic replacement avoids overwriting unrelated production workflow changes.
DO $migration$
DECLARE
 definition text;
 begin_at integer;
 end_offset integer;
 old_segment text;
 new_segment text := $replacement$when 'reject_ai' then
  -- Stylist review is confirmation-only; an accidental ai.reject grant does
  -- not allow the stylist account to reject creator photos.
  if t.status<>'review' or role_name='stylist'
     or not private.has_permission(uid,'ai.reject') then
   raise exception 'Нет прав на отправку AI-фотографий на доработку' using errcode='42501';
  end if;
  -- Reject legacy clients choosing the removed stylist rejection path.
  if p_payload ? 'reviewer_role'
     and p_payload->>'reviewer_role'<>'manager' then
   raise exception 'Отправка фотографий на доработку от имени стилиста недоступна' using errcode='42501';
  end if;
  $replacement$;
BEGIN
 SELECT pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure)
   INTO definition;
 IF position('Stylist review is confirmation-only' in definition)=0 THEN
  begin_at := position($needle$when 'reject_ai' then$needle$ in definition);
  IF begin_at=0 THEN
   RAISE EXCEPTION 'Cannot locate reject_ai branch in public.task_transition';
  END IF;
  end_offset := position(
    $needle$reason:=nullif(btrim(p_payload->>'reason'),'');$needle$
    in substr(definition,begin_at)
  );
  IF end_offset=0 THEN
   RAISE EXCEPTION 'Cannot locate rejection reason check in public.task_transition';
  END IF;
  old_segment := substr(definition,begin_at,end_offset-1);
  EXECUTE replace(definition,old_segment,new_segment);
 END IF;
END
$migration$;
