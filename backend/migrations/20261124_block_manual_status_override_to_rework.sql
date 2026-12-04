-- Manual change_status cannot set rework/design_rework; the dedicated
-- reject_ai / reject_design paths remain the only way into those statuses.
-- This migration does not alter existing task rows, roles, or review events.
do $restrict_rework_override$
declare
 definition text;
begin
 definition:=pg_get_functiondef('public.task_transition(text,uuid,text,jsonb)'::regprocedure);
 if position('  -- Do not bypass the photo review flow with a generic status override.
  -- reject_ai and reject_design each verify the right review stage, selected
  -- photo slots, reviewer permissions and a nonempty reason.
  if target_status in (''rework'',''design_rework'') then
   raise exception ''Для доработки откройте этап проверки, выберите фотографии и укажите причину'' using errcode=''22023'';
  end if;' in definition)>0 then
  return;
 end if;
 if position('  if target_status in (''rework'',''design_rework'')
     and nullif(btrim(p_payload->>''reason''),'''') is null then
   raise exception ''Укажите причину доработки'' using errcode=''22023'';
  end if;' in definition)=0 then
  raise exception 'Unexpected task_transition version: rework guard not found';
 end if;
 definition:=replace(definition,'  if target_status in (''rework'',''design_rework'')
     and nullif(btrim(p_payload->>''reason''),'''') is null then
   raise exception ''Укажите причину доработки'' using errcode=''22023'';
  end if;','  -- Do not bypass the photo review flow with a generic status override.
  -- reject_ai and reject_design each verify the right review stage, selected
  -- photo slots, reviewer permissions and a nonempty reason.
  if target_status in (''rework'',''design_rework'') then
   raise exception ''Для доработки откройте этап проверки, выберите фотографии и укажите причину'' using errcode=''22023'';
  end if;');
 execute definition;
end
$restrict_rework_override$;