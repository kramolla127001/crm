-- Show every active catalog article when the creation picker is empty.
-- Keep the 12-result bound for typed searches and all existing session/RBAC checks.
CREATE OR REPLACE FUNCTION public.local_product_suggestions(p_token text, p_query text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
   'category',x.category
 ) ORDER BY x.rank,x.article),'[]'::jsonb) INTO result
 FROM (
  SELECT p.id,p.article,p.product_url,p.category,
         CASE WHEN lower(p.article)=lower(q) THEN 0
              WHEN left(lower(p.article),char_length(q))=lower(q) THEN 1
              ELSE 2 END AS rank
  FROM public.catalog_products p
  WHERE p.active AND (q='' OR strpos(lower(p.article),lower(q))>0)
  ORDER BY rank,p.article LIMIT (CASE WHEN q='' THEN NULL ELSE 12 END)
 ) x;
 RETURN result;
END
$function$;
