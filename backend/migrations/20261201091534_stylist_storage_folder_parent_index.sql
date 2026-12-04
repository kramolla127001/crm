-- Applied in Supabase on 2026-12-01 (version 20261201091534).
-- Empty SQL-registered folders are immediately visible in the CRM explorer.
ALTER TABLE public.stylist_library_folders
ADD COLUMN IF NOT EXISTS parent_path text GENERATED ALWAYS AS (
 CASE WHEN position('/' IN storage_path)>0
 THEN regexp_replace(storage_path,'/[^/]*$','') ELSE '' END
) STORED;
CREATE INDEX IF NOT EXISTS stylist_library_folders_parent_path_idx
ON public.stylist_library_folders(parent_path,name_ru);
