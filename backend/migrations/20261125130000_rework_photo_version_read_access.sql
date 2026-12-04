-- Historical versions remain available to assigned producers only during
-- their active rework, and only for pending/rejected slots.
-- Preserve existing reviewer history-reading rights; version selection
-- in the task card is separately limited by the current UI stage.
CREATE OR REPLACE FUNCTION private.can_review_asset_versions(p_slot uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
 SELECT EXISTS(
  SELECT 1
  FROM public.asset_slots s
  JOIN public.tasks t ON t.id=s.task_id
  WHERE s.id=p_slot
    AND s.removed_at IS NULL
    AND private.can_view_task(t.id)
    AND (
      (s.kind='ai' AND (
        private.has_permission(auth.uid(),'ai.approve')
        OR private.has_permission(auth.uid(),'ai.reject')
      ))
      OR (s.kind='design' AND (
        private.has_permission(auth.uid(),'design.approve')
        OR private.has_permission(auth.uid(),'design.reject')
      ))
      OR (s.kind='ai' AND t.status='rework'
        AND s.review_state IN ('pending','rejected')
        AND t.creator_id=auth.uid()
        AND private.has_permission(auth.uid(),'files.upload_ai'))
      OR (s.kind='design' AND t.status='design_rework'
        AND s.review_state IN ('pending','rejected')
        AND t.designer_id=auth.uid()
        AND private.has_permission(auth.uid(),'files.upload_design'))
    )
 );
$$;
REVOKE ALL ON FUNCTION private.can_review_asset_versions(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION private.can_review_asset_versions(uuid) TO authenticated,service_role;
