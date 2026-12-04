-- Make the current AI review cycle confirmable with a single stylist approval.
-- Preserve previous verification cycles, existing tasks, photos and all audit events.
DO $patch$
DECLARE
 definition_before text;
 definition_after text;
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO definition_before
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='task_transition'
   AND pg_get_function_identity_arguments(p.oid)='p_type text, p_task_id uuid, p_action text, p_payload jsonb';
 IF definition_before IS NULL THEN
  RAISE EXCEPTION 'Expected task_transition signature was not found';
 END IF;

 -- Administrators with workflow override may act as a stylist, as long as
 -- they also have styling.review (superuser has all permissions).
 definition_after:=replace(definition_before,
$old$
  if (t.stylist_id is not null and uid<>t.stylist_id)
   or (t.stylist_id is null and role_name<>'stylist') then
$old$,
$new$
  if not private.has_permission(uid,'workflow.override') and (
   (t.stylist_id is not null and uid<>t.stylist_id)
   or (t.stylist_id is null and role_name<>'stylist')
  ) then
$new$);
 IF definition_after=definition_before THEN
  RAISE EXCEPTION 'Stylist review authorization guard was not found';
 END IF;

 -- The removed checkbox must not allow unchecking confirmation via API.
 definition_before:=definition_after;
 definition_after:=replace(definition_before,
$old$
  if jsonb_typeof(p_payload->'checked') is distinct from 'boolean' then
   raise exception 'Укажите отметку проверки' using errcode='22023';
  end if;
$old$,
$new$
  if p_payload->'checked' is distinct from 'true'::jsonb then
   raise exception 'Проверка стилиста подтверждается только кнопкой «Утвердить»' using errcode='22023';
  end if;
$new$);
 IF definition_after=definition_before THEN
  RAISE EXCEPTION 'Old checkbox payload validation was not found';
 END IF;

 definition_before:=definition_after;
 definition_after:=replace(definition_before,
$old$
  update public.tasks set stylist_reviewed_cycle=
   case when (p_payload->>'checked')::boolean then t.current_cycle else null end
  where id=t.id;
$old$,
$new$
  update public.tasks set stylist_reviewed_cycle=t.current_cycle where id=t.id;
$new$);
 IF definition_after=definition_before THEN
  RAISE EXCEPTION 'Old checkbox update was not found';
 END IF;

 EXECUTE definition_after;
END
$patch$;

-- Leaders approve/reject as managers; only stylists and superusers get the
-- stylist confirmation button by default. Other custom role grants are intact.
DELETE FROM public.app_role_permissions
 WHERE role_slug='production_head' AND permission_key='styling.review';
UPDATE public.app_permissions
 SET label='Утверждать AI-изображения как стилист'
 WHERE key='styling.review';
