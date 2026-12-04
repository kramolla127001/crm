-- Applied to production Supabase project oyrpoxnmprwomcbkjgfv on 2026-11-20.
-- Design replacement uploads now follow the same selected-rework rule as AI:
-- only rejected design slots can receive another version during design_rework.
-- The Storage gateway and asset_command now agree, avoiding orphan uploads.

CREATE OR REPLACE FUNCTION private.can_upload_asset(p_path text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from public.asset_slots s join public.tasks t on t.id=s.task_id
 where split_part(p_path,'/',1)=t.id::text and split_part(p_path,'/',2)=s.id::text
 and s.removed_at is null and s.purge_token is null
 and private.can_view_task(t.id) and (
 (s.kind='manager_reference' and private.has_permission(auth.uid(),'files.upload_manager') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status not in ('completed','cancelled') and not exists(select 1 from public.asset_versions av where av.slot_id=s.id))
 or (s.kind='stylist_reference' and private.has_permission(auth.uid(),'files.upload_stylist') and (t.stylist_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and t.status='stylist' and not exists(select 1 from public.asset_versions av where av.slot_id=s.id))
 or (s.kind='ai' and private.has_permission(auth.uid(),'files.upload_ai') and (auth.uid()=t.creator_id or private.has_permission(auth.uid(),'workflow.override')) and ((not exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status in ('in_progress','rework')) or (exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status='rework' and s.review_state='rejected')))
 or (s.kind='design' and private.has_permission(auth.uid(),'files.upload_design') and (t.designer_id=auth.uid() or private.has_permission(auth.uid(),'workflow.override')) and ((not exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status in ('design','design_rework')) or (exists(select 1 from public.asset_versions av where av.slot_id=s.id) and t.status='design_rework' and s.review_state='rejected')))
 or (s.kind='test_screenshot' and private.has_permission(auth.uid(),'files.upload_test') and (auth.uid()=t.created_by or private.has_permission(auth.uid(),'workflow.override')) and t.status='testing')
 ))
$function$;
