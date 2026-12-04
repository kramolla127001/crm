-- Prevent any image uploads while the task waits in a "К выполнению"
-- stage. Initial intake is the only exception: manager-reference gallery
-- uploads retain their existing role and ownership validation.
create or replace function private.is_task_preparation_stage(p_task_id uuid)
returns boolean
language sql stable security definer
set search_path to ''
as $$
 select exists(
  select 1 from public.tasks t
  where t.id=p_task_id and (
   t.status in ('to_do','ready')
   or (t.status='stylist' and coalesce(
    t.workflow_stage_id,
    case when t.stylist_id is null then 'styling.queue' else 'styling.active' end
   )='styling.queue')
  )
 );
$$;

do $apply$
declare
 f record;
 definition text;
 prior_guard constant text := 'and t.status not in (''completed'',''cancelled'')';
 next_guard constant text :=
  'and t.status not in (''completed'',''cancelled'')'
  ||' and not (t.status<>''to_do'' and private.is_task_preparation_stage(t.id))';
 anchor text;
 replacement text;
 expected integer;
 actual integer;
begin
 -- A manager slot is checked in two places: reserve and authorize upload.
 for f in select p.oid,n.nspname,p.proname
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname='asset_command')
    or (n.nspname='private' and p.proname='can_upload_asset')
 loop
  definition:=pg_get_functiondef(f.oid);
  expected:=case when f.proname='asset_command' then 2 else 1 end;
  actual:=(length(definition)-length(replace(definition,prior_guard,'')))/
   length(prior_guard);
  if actual<>expected then
   raise exception 'Unexpected manager-upload guard in %.% (% instead of %)',
    f.nspname,f.proname,actual,expected;
  end if;
  execute replace(definition,prior_guard,next_guard);
 end loop;

 -- Reject comment-photo bytes before the file is uploaded to Storage.
 select pg_get_functiondef(p.oid) into definition
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname='local_stage_comment_photo_access';
 anchor:='return jsonb_build_object(''actor_id'',v_actor);';
 if definition is null or
  (length(definition)-length(replace(definition,anchor,'')))<>length(anchor) then
  raise exception 'Unexpected stage comment upload guard';
 end if;
 replacement:=
  'if private.is_task_preparation_stage(p_task_id) then'
   ||chr(10)||'  raise exception ''Фотографии нельзя загружать на этапе «К выполнению»'' using errcode=''42501'';'
   ||chr(10)||' end if;'
   ||chr(10)||' ';
 execute replace(definition,anchor,replacement||anchor);

 -- If the stage changes while the user is uploading a photo, final
 -- registration still cannot attach it to a preparation-stage comment.
 select pg_get_functiondef(p.oid) into definition
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname='local_add_stage_comment_with_photos';
 anchor:='v_count:=jsonb_array_length(v_photos);';
 if definition is null or
  (length(definition)-length(replace(definition,anchor,'')))<>length(anchor) then
  raise exception 'Unexpected stage comment attachment guard';
 end if;
 replacement:=anchor||chr(10)
   ||' if v_count>0 and private.is_task_preparation_stage(p_task_id) then'
   ||chr(10)||'  raise exception ''Фотографии нельзя загружать на этапе «К выполнению»'' using errcode=''42501'';'
   ||chr(10)||' end if;';
 execute replace(definition,anchor,replacement);
end
$apply$;
