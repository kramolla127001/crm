-- Authoritative catalog for task creation. External website import is separate.
CREATE TABLE IF NOT EXISTS public.catalog_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  article text NOT NULL
    CHECK (char_length(article) BETWEEN 1 AND 100
      AND article=btrim(article) AND article !~ '[[:cntrl:]]'),
  product_url text NOT NULL
    CHECK (char_length(product_url) BETWEEN 10 AND 2048
      AND product_url ~* '^https?://[^[:space:]]+$'),
  category_id uuid NOT NULL REFERENCES public.categories(id) ON DELETE RESTRICT,
  external_category text,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS catalog_products_article_ci_key
  ON public.catalog_products (lower(article));
CREATE INDEX IF NOT EXISTS catalog_products_category_idx
  ON public.catalog_products(category_id) WHERE active;
ALTER TABLE public.catalog_products ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.catalog_products FROM PUBLIC,anon,authenticated;
GRANT ALL ON public.catalog_products TO service_role;

CREATE OR REPLACE FUNCTION private.touch_catalog_products_updated_at()
RETURNS trigger LANGUAGE plpgsql SET search_path TO ''
AS $update$
BEGIN
 NEW.updated_at:=now();
 RETURN NEW;
END
$update$;
DROP TRIGGER IF EXISTS catalog_products_timestamp ON public.catalog_products;
CREATE TRIGGER catalog_products_timestamp BEFORE UPDATE
ON public.catalog_products FOR EACH ROW
EXECUTE FUNCTION private.touch_catalog_products_updated_at();
REVOKE ALL ON FUNCTION private.touch_catalog_products_updated_at()
FROM PUBLIC,anon,authenticated;

-- Separate CRM-session-checked search, never expose catalog to the anon Data API.
CREATE OR REPLACE FUNCTION public.local_product_suggestions(
  p_token text,p_query text DEFAULT ''
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $lookup$
DECLARE uid uuid; q text:=btrim(coalesce(p_query,'')); result jsonb;
BEGIN
 uid:=private.local_actor(p_token);
 IF uid IS NULL THEN
  RAISE EXCEPTION 'Сессия истекла' USING ERRCODE='28000';
 END IF;
 IF NOT private.has_permission(uid,'tasks.create') THEN
  RAISE EXCEPTION 'Нет прав на создание заявок' USING ERRCODE='42501';
 END IF;
 IF char_length(q)>100 OR q ~ '[[:cntrl:]]' THEN
  RAISE EXCEPTION 'Некорректный запрос поиска' USING ERRCODE='22023';
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',x.id,'article',x.article,'product_url',x.product_url,
   'category_id',x.category_id,'category_name',x.category_name,'route',x.route
 ) ORDER BY x.rank,x.article),'[]'::jsonb) INTO result
 FROM (
  SELECT p.id,p.article,p.product_url,p.category_id,
         c.name AS category_name,c.route,
         CASE WHEN lower(p.article)=lower(q) THEN 0
              WHEN left(lower(p.article),char_length(q))=lower(q) THEN 1
              ELSE 2 END AS rank
  FROM public.catalog_products p
  JOIN public.categories c ON c.id=p.category_id
  WHERE p.active AND c.active AND c.deleted_at IS NULL
    AND (q='' OR strpos(lower(p.article),lower(q))>0)
  ORDER BY rank,p.article LIMIT 12
 ) x;
 RETURN result;
END
$lookup$;
REVOKE ALL ON FUNCTION public.local_product_suggestions(text,text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.local_product_suggestions(text,text) TO service_role;
