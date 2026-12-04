-- Design reviewer and assigned producer access to design materials.
-- Already applied to the external production Supabase project oyrpoxnmprwomcbkjgfv
-- on 2026-11-20 via migration: design_review_role_visibility_20261120.
-- Keep this snapshot in the repository so future deployments preserve the access rule.

CREATE OR REPLACE FUNCTION private.can_view_slot(p_slot uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS (
  SELECT 1
  FROM public.asset_slots s
  JOIN public.tasks t ON t.id=s.task_id
  WHERE s.id=p_slot AND private.can_view_task(t.id)
    AND (
      private.has_permission(auth.uid(),'files.view_internal')
      OR (
        private.has_permission(auth.uid(),'files.view_approved')
        AND (
          s.kind IN ('manager_reference','test_screenshot')
          OR (s.kind='ai' AND s.review_state='approved' AND t.ai_approved_at IS NOT NULL)
          OR (s.kind='design' AND s.review_state='approved' AND t.status='completed')
        )
      )
      OR (
        private.has_permission(auth.uid(),'files.view_design')
        AND (
          (s.kind='ai' AND s.review_state='approved' AND t.ai_approved_at IS NOT NULL)
          OR (s.kind='design' AND t.ai_approved_at IS NOT NULL)
        )
      )
      OR (
        s.kind='design'
        AND (
          (t.status IN ('design','design_rework')
           AND private.has_permission(auth.uid(),'files.upload_design')
           AND (t.designer_id=auth.uid() OR private.has_permission(auth.uid(),'workflow.override')))
          OR
          (t.status IN ('design_review','design_rework','completed')
           AND (
             private.has_permission(auth.uid(),'design.approve')
             OR private.has_permission(auth.uid(),'design.reject')
           ))
        )
      )
    )
 );
$function$;
