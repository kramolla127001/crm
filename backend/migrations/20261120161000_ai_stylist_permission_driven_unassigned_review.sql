-- Custom roles with styling.review may confirm an unassigned stylist review.
-- When a stylist is assigned, only that user or a workflow override can confirm.
-- The production_head role has no stylist-review grant after the preceding migration.
DO $patch$
DECLARE before_definition text; after_definition text;
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO before_definition
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='public' AND p.proname='task_transition'
   AND pg_get_function_identity_arguments(p.oid)='p_type text, p_task_id uuid, p_action text, p_payload jsonb';
 IF before_definition IS NULL THEN RAISE EXCEPTION 'task_transition not found'; END IF;
 after_definition:=replace(before_definition,
$old$
  if not private.has_permission(uid,'workflow.override') and (
   (t.stylist_id is not null and uid<>t.stylist_id)
   or (t.stylist_id is null and role_name<>'stylist')
  ) then
$old$,
$new$
  if t.stylist_id is not null and uid<>t.stylist_id
   and not private.has_permission(uid,'workflow.override') then
$new$);
 IF after_definition=before_definition THEN
  RAISE EXCEPTION 'Expected stylist-review guard not found';
 END IF;
 EXECUTE after_definition;
END
$patch$;
