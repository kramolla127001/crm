-- Russian display names are metadata, never Supabase Storage object keys.
-- A folder registry is needed because a folder can exist before its image
-- rows have been visited/synchronized into stylist_library_files.
CREATE TABLE IF NOT EXISTS public.stylist_library_folders(
 storage_path text PRIMARY KEY
   CHECK (length(storage_path) BETWEEN 1 AND 500
     AND left(storage_path,1)<>'/'
     AND right(storage_path,1)<>'/'
     AND position(chr(92) IN storage_path)=0
     AND storage_path !~ '(^|/)\\.{1,2}(/|$)'
     AND storage_path !~ '[[:cntrl:]]'),
 name_ru text NOT NULL
   CHECK (length(btrim(name_ru)) BETWEEN 1 AND 200
     AND position('/' IN name_ru)=0
     AND position(chr(92) IN name_ru)=0
     AND name_ru !~ '[[:cntrl:]]'),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.stylist_library_folders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stylist_library_folders FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.stylist_library_folders TO service_role;

ALTER TABLE public.stylist_library_files
 ADD COLUMN IF NOT EXISTS folder_name_ru text;
ALTER TABLE public.stylist_library_files
 DROP CONSTRAINT IF EXISTS stylist_library_files_folder_name_ru_check;
ALTER TABLE public.stylist_library_files
 ADD CONSTRAINT stylist_library_files_folder_name_ru_check
 CHECK (folder_name_ru IS NULL OR
   (length(btrim(folder_name_ru)) BETWEEN 1 AND 200 AND
    position('/' IN folder_name_ru)=0 AND
    position(chr(92) IN folder_name_ru)=0 AND
    folder_name_ru !~ '[[:cntrl:]]'));
CREATE INDEX IF NOT EXISTS stylist_library_files_folder_name_ru_idx
 ON public.stylist_library_files(folder_name_ru,folder_path);

-- The catalog's imported English category is an external identifier;
-- do not rewrite it. An independent Russian name is used for navigation.
ALTER TABLE public.catalog_products ADD COLUMN IF NOT EXISTS category_ru text;
ALTER TABLE public.catalog_products
 DROP CONSTRAINT IF EXISTS catalog_products_category_ru_check;
ALTER TABLE public.catalog_products
 ADD CONSTRAINT catalog_products_category_ru_check
 CHECK (category_ru IS NULL OR
  (length(btrim(category_ru)) BETWEEN 1 AND 200 AND category_ru !~ '[[:cntrl:]]'));

-- Initial translations of the four actual categories and folders.
-- These values can subsequently be edited in Supabase Table Editor.
INSERT INTO public.stylist_library_folders(storage_path,name_ru)
VALUES ('Dress','Платье'),('Jeans','Джинсы'),('Shorts','Шорты'),('Skirt','Юбка')
ON CONFLICT (storage_path) DO NOTHING;

-- Other existing folders retain their storage name until manually translated.
INSERT INTO public.stylist_library_folders(storage_path,name_ru)
SELECT DISTINCT folder_path,regexp_replace(folder_path,'^.*/','')
FROM public.stylist_library_files WHERE folder_path<>''
ON CONFLICT (storage_path) DO NOTHING;

UPDATE public.catalog_products
 SET category_ru=CASE category
  WHEN 'Dress' THEN 'Платье'
  WHEN 'Jeans' THEN 'Джинсы'
  WHEN 'Shorts' THEN 'Шорты'
  WHEN 'Skirt' THEN 'Юбка' END
WHERE category_ru IS NULL AND category IN ('Dress','Jeans','Shorts','Skirt');

-- Keep the file catalog's Russian folder label in sync with the
-- authoritative folder label, including subsequent admin edits.
CREATE OR REPLACE FUNCTION private.sync_stylist_folder_label()
RETURNS trigger LANGUAGE plpgsql SET search_path TO ''
AS $func$
BEGIN
 UPDATE public.stylist_library_files
 SET folder_name_ru=NEW.name_ru
 WHERE folder_path=NEW.storage_path AND
       folder_name_ru IS DISTINCT FROM NEW.name_ru;
 RETURN NEW;
END
$func$;
DROP TRIGGER IF EXISTS trg_stylist_folder_label ON public.stylist_library_folders;
CREATE TRIGGER trg_stylist_folder_label
 AFTER INSERT OR UPDATE OF name_ru ON public.stylist_library_folders
 FOR EACH ROW EXECUTE FUNCTION private.sync_stylist_folder_label();

-- Sync assigns a stored Russian folder name whenever a new image is
-- discovered, or a Storage object is moved into a different folder.
CREATE OR REPLACE FUNCTION private.set_stylist_file_folder_label()
RETURNS trigger LANGUAGE plpgsql SET search_path TO ''
AS $func$
BEGIN
 IF NEW.folder_path='' THEN
  NEW.folder_name_ru=NULL;
 ELSE
  SELECT f.name_ru INTO NEW.folder_name_ru
  FROM public.stylist_library_folders f
  WHERE f.storage_path=NEW.folder_path;
  IF NEW.folder_name_ru IS NULL THEN
   NEW.folder_name_ru=regexp_replace(NEW.folder_path,'^.*/','');
  END IF;
 END IF;
 RETURN NEW;
END
$func$;
DROP TRIGGER IF EXISTS trg_stylist_file_folder_label ON public.stylist_library_files;
CREATE TRIGGER trg_stylist_file_folder_label
 BEFORE INSERT OR UPDATE OF folder_path ON public.stylist_library_files
 FOR EACH ROW EXECUTE FUNCTION private.set_stylist_file_folder_label();

UPDATE public.stylist_library_files c
 SET folder_name_ru=f.name_ru
 FROM public.stylist_library_folders f
 WHERE f.storage_path=c.folder_path
 AND c.folder_name_ru IS DISTINCT FROM f.name_ru;

-- Newly created metadata and procedural functions must not be callable from
-- the public Data API. All reads/edits remain CRM gateway service_role only.
REVOKE ALL ON FUNCTION private.sync_stylist_folder_label() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.set_stylist_file_folder_label() FROM PUBLIC,anon,authenticated;
