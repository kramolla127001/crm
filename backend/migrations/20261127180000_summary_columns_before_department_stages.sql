-- Place each read-only summary column immediately before the department it summarizes.
-- This migration changes presentation order ONLY. No task status or RBAC grant changes.
DO $verify_workflow_catalog$
BEGIN
 IF (SELECT count(*) FROM public.workflow_column_definitions) <> 20
    OR (SELECT count(*) FROM public.workflow_column_definitions
        WHERE id = ANY(ARRAY['intake.todo','manager.styling','styling.queue','styling.active','styling.done','manager.creator','creator.active','creator.review','creator.done','manager.design','design.queue','design.active','design.review','design.done','manager.testing','testing.queue','testing.active','testing.done','global.completed','global.cancelled']::text[])) <> 20
 THEN RAISE EXCEPTION 'Unexpected workflow column catalog; review its IDs before reordering';
 END IF;
END $verify_workflow_catalog$;

WITH canonical(id,position) AS (
 VALUES
 ('intake.todo',1),
 ('manager.styling',2),
 ('styling.queue',3),
 ('styling.active',4),
 ('styling.done',5),
 ('manager.creator',6),
 ('creator.active',7),
 ('creator.review',8),
 ('creator.done',9),
 ('manager.design',10),
 ('design.queue',11),
 ('design.active',12),
 ('design.review',13),
 ('design.done',14),
 ('manager.testing',15),
 ('testing.queue',16),
 ('testing.active',17),
 ('testing.done',18),
 ('global.completed',19),
 ('global.cancelled',20)
)
UPDATE public.workflow_column_definitions d
SET sort_order=canonical.position
FROM canonical
WHERE d.id=canonical.id
 AND d.sort_order IS DISTINCT FROM canonical.position;

-- Keep each role's exact selected column set, in the new canonical order.
UPDATE public.app_roles r
SET workflow_columns = ARRAY(
 SELECT d.id
 FROM public.workflow_column_definitions d
 WHERE d.id=ANY(r.workflow_columns)
 ORDER BY d.sort_order
)
WHERE r.workflow_columns IS DISTINCT FROM ARRAY(
 SELECT d.id
 FROM public.workflow_column_definitions d
 WHERE d.id=ANY(r.workflow_columns)
 ORDER BY d.sort_order
);

-- New roles without an explicit list inherit the same sequence.
ALTER TABLE public.app_roles ALTER COLUMN workflow_columns SET DEFAULT
ARRAY['intake.todo','manager.styling','styling.queue','styling.active','styling.done','manager.creator','creator.active','creator.review','creator.done','manager.design','design.queue','design.active','design.review','design.done','manager.testing','testing.queue','testing.active','testing.done','global.completed','global.cancelled']::text[];
