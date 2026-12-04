-- Forbid every styling -> creator handoff without a saved stylist image.
-- This covers the handoff button, status selection, Kanban and status overrides.
CREATE OR REPLACE FUNCTION private.require_stylist_photo_before_creator()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
 IF NOT EXISTS (
  SELECT 1 FROM public.asset_slots s
  JOIN public.asset_versions v ON v.id=s.current_version_id
  WHERE s.task_id=NEW.id
    AND s.kind='stylist_reference'
    AND s.removed_at IS NULL
    AND s.current_version_id IS NOT NULL
    AND v.file_purged_at IS NULL
 ) THEN
  RAISE EXCEPTION 'Перед передачей креатору загрузите хотя бы одно изображение стилиста'
   USING ERRCODE='22023';
 END IF;
 RETURN NEW;
END
$function$;

DROP TRIGGER IF EXISTS require_stylist_photo_before_creator ON public.tasks;
CREATE TRIGGER require_stylist_photo_before_creator
BEFORE UPDATE OF status ON public.tasks
FOR EACH ROW
WHEN (OLD.status='stylist' AND NEW.status='in_progress')
EXECUTE FUNCTION private.require_stylist_photo_before_creator();
