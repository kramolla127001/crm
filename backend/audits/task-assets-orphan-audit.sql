-- CRM task-assets inventory (READ ONLY): deliberately no DELETE.
-- Run as a trusted database administrator. Do not expose this through the Data API.
-- A missing FK alone does not prove that an object may be deleted; activity
-- snapshots, in-flight uploads, manual backups and retention need separate review.
-- Aged candidates are only candidates for manual approval and backup.
WITH known_paths AS (
  SELECT storage_path AS path FROM public.asset_versions
  UNION
  SELECT storage_path FROM public.task_stage_comment_photos
  UNION
  SELECT storage_path FROM private.task_creation_files
  UNION
  SELECT row->>'path'
    FROM public.task_phase_snapshots p
    CROSS JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(p.file_versions)='array'
        THEN p.file_versions ELSE '[]'::jsonb END
    ) row
),
objects AS (
  SELECT o.name, o.created_at,
    CASE WHEN o.metadata->>'size' ~ '^[0-9]+$'
      THEN (o.metadata->>'size')::bigint ELSE 0 END AS bytes,
    EXISTS(SELECT 1 FROM known_paths kp WHERE kp.path=o.name) AS linked,
    EXISTS(SELECT 1 FROM public.tasks t
      WHERE t.id::text=split_part(o.name,'/',1)) AS task_exists,
    EXISTS(SELECT 1 FROM private.task_creation_drafts d
      WHERE d.id::text=split_part(o.name,'/',1)) AS draft_exists,
    EXISTS(SELECT 1 FROM public.task_phase_snapshots p
      WHERE p.event_snapshot::text LIKE '%'||o.name||'%'
         OR p.task_snapshot::text LIKE '%'||o.name||'%') AS archive_mentions_path
  FROM storage.objects o WHERE o.bucket_id='task-assets'
),
classified AS (
  SELECT *,
    CASE
      WHEN linked OR archive_mentions_path THEN 'linked_or_archived'
      WHEN task_exists OR draft_exists THEN 'parent_exists_check_upload_state'
      WHEN created_at > now()-INTERVAL '14 days' THEN 'unlinked_recent_hold'
      ELSE 'aged_unlinked_review_only'
    END AS classification
  FROM objects
)
SELECT classification, count(*) AS files,
  sum(bytes) AS total_bytes,
  min(created_at) AS first_uploaded, max(created_at) AS last_uploaded
FROM classified
GROUP BY classification
ORDER BY total_bytes DESC;

-- Before ANY later clean-up:
-- 1. Review all paths and their business retention requirements.
-- 2. Export an independent backup of the original Storage objects.
-- 3. Re-run this inventory immediately before each batch.
-- 4. Delete via the authenticated Supabase Storage API, never by SQL DELETE
--    against storage.objects; audit and deletion are intentionally separate.
