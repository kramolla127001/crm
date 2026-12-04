-- Applied migration crm_photo_reselect_retention_20261126.
-- Reusing an old uploaded photo version never copies bytes. On selecting a
-- historical version, record the previous current version ID in task_events,
-- so the photo retention job can apply seven days from its last deactivation.
-- Lock the associated asset slot during retention claims as well, preventing
-- a claimed version from becoming current concurrently with file cleanup.
DO $reselect$
DECLARE definition text;
BEGIN
  SELECT pg_get_functiondef('public.local_select_asset_version(text,uuid,uuid,uuid)'::regprocedure)
    INTO definition;
  IF position('''version'',v.version_number,''mode'',''reselect'')' IN definition)=0 THEN
    RAISE EXCEPTION 'Version selection event definition has changed';
  END IF;
  EXECUTE replace(definition,
    '''version'',v.version_number,''mode'',''reselect'')',
    '''version'',v.version_number,''mode'',''reselect'',''previous_version_id'',s.current_version_id)');
END $reselect$;

DO $retention$
DECLARE definition text;
BEGIN
 SELECT pg_get_functiondef('public.crm_retention_claim(integer)'::regprocedure) INTO definition;
 IF position('join public.asset_slots s on s.id=v.slot_id' IN definition)=0
    OR position('and r.replaced_at is not null' IN definition)=0
    OR position('for update of v skip locked' IN definition)=0 THEN
   RAISE EXCEPTION 'Unexpected retention claim definition';
 END IF;
 definition:=replace(definition,
   'join public.asset_slots s on s.id=v.slot_id',
   'join public.asset_slots s on s.id=v.slot_id
   left join lateral (
    select max(e.created_at) as reselected_at
    from public.task_events e
    where e.task_id=s.task_id and e.action=''asset_version''
      and e.details->>''previous_version_id''=v.id::text
   ) last_reselect on true');
 definition:=replace(definition,
   'and r.replaced_at is not null
    and r.replaced_at<=now()-interval ''7 days''',
   'and (r.replaced_at is not null or last_reselect.reselected_at is not null)
    and greatest(coalesce(r.replaced_at,''-infinity''::timestamptz),
                 coalesce(last_reselect.reselected_at,''-infinity''::timestamptz))
         <=now()-interval ''7 days''');
 definition:=replace(definition,
   'order by r.replaced_at,v.id',
   'order by greatest(coalesce(r.replaced_at,''-infinity''::timestamptz),
                       coalesce(last_reselect.reselected_at,''-infinity''::timestamptz)),v.id');
 definition:=replace(definition,
   'for update of v skip locked',
   'for update of v,s skip locked');
 EXECUTE definition;
END $retention$;
