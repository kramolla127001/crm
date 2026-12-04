# CRM image storage policy

The bucket `task-assets` remains **private**. All uploads continue through
`crm-gateway` and existing CRM session checks, format/signature validation,
metadata sanitization and version history remain unchanged.

## New uploads

`src/lib/image-optimization.ts` optimizes images in the browser before
transmission. If encoding is unavailable or yields less than 12% savings,
the original file is uploaded. The Edge Function still validates every byte.

| Material | Policy |
| --- | --- |
| Manager and stylist references | Try WebP, quality 0.86, maximum 2048px side |
| AI creator images | Try WebP, quality 0.90, maximum 2560px side |
| Designer artwork | Preserve original bytes |
| Testing screenshots | Preserve original bytes |
| Comment JPEG photos | Try WebP, quality 0.92, maximum 2048px side |
| Comment PNG screenshots | Preserve original bytes |
| Animated GIF | Preserve frames and original file |

We never upscale. Minimum source is 160 KiB. Files exceeding the existing 15
MiB upload limit are still rejected before encoding. Browser failures revert to
the original file, not to a corrupt or mislabeled upload. Metadata registered
in `asset_versions` and comments matches the **actual stored MIME and filename**.
Users downloading an optimized file receive WebP bytes.

Source files aren't stored as extra copies. This intentionally changes the
downloaded file format for eligible images; use the original outside CRM when
pixel-perfect fidelity is contractually required.

## Existing objects

Optimizing **new uploads does not shrink existing objects**. All existing
versions and archives are untouched by the frontend feature. Avoid rewriting
objects directly: an asset can have several historic versions, and a path may
also appear inside archived JSON. Any migration of old files needs a copy,
pixel-level validation, metadata updates and a rollback plan.

Run the **read-only** inventory query at
`backend/audits/task-assets-orphan-audit.sql` to find potential unreferenced
objects. It checks `asset_versions`, staged comments, active draft files,
phase snapshot paths and textual snapshot references. It additionally protects
paths whose task/draft parent exists, and **holds new orphans for 14 days**.

An orphan candidate is **not authorization to delete it**: first validate
retention policy and independent backup, then rerun the report. When deletion
is eventually approved, use the **Supabase Storage API** instead of directly
deleting rows from `storage.objects`.

## Verification

Unit tests:
- `src/test/image-optimization.test.ts`: size, format, fidelity exceptions,
  fallback and cancellation.
- `src/test/storage-upload-optimization.test.ts`: uploaded bytes and version
  metadata use the converted MIME type and filename.

The live Supabase Edge Function did not need to change: it already accepts
and sanitizes `image/webp`.
