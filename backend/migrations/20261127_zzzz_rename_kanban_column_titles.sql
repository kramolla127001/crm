-- Rename presentation labels only; keep persistent column IDs, routes,
-- permissions, board ordering, drag-and-drop and historical stages unchanged.
UPDATE public.workflow_column_definitions AS c
SET title = mapping.new_title
FROM (VALUES
  ('manager.styling','У стилиста'),
  ('manager.design','У дизайнера'),
  ('manager.testing','У тестировщика'),
  ('testing.queue','К тестированию')
) AS mapping(id,new_title)
WHERE c.id = mapping.id AND c.title IS DISTINCT FROM mapping.new_title;

DO $verify_column_labels$
BEGIN
 IF (SELECT count(*) FROM public.workflow_column_definitions
     WHERE (id='manager.styling' AND title='У стилиста')
        OR (id='manager.design' AND title='У дизайнера')
        OR (id='manager.testing' AND title='У тестировщика')
        OR (id='testing.queue' AND title='К тестированию')) <> 4 THEN
  RAISE EXCEPTION 'One or more workflow column labels were not updated';
 END IF;
END $verify_column_labels$;
