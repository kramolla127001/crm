create or replace function public.local_create_product(p_token text, p_article text, p_category text, p_url text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := private.local_actor(p_token);
  product_id uuid;
begin
  if actor is null then raise exception 'Сессия истекла' using errcode = '28000'; end if;
  if not coalesce(private.has_permission(actor,'tasks.create'), false) then
    raise exception 'Нет прав на добавление товаров' using errcode = '42501';
  end if;
  p_article := btrim(coalesce(p_article,''));
  p_category := btrim(coalesce(p_category,''));
  p_url := btrim(coalesce(p_url,''));
  if length(p_article) not between 1 and 100 or length(p_category) not between 1 and 200
     or (p_article || p_category) ~ '[[:cntrl:]]' or length(p_url) not between 10 and 2048
     or p_url !~* '^https?://[^/[:space:]?#]+[^[:space:]]*$' then
    raise exception 'Некорректные данные товара' using errcode = '22023';
  end if;
  insert into public.catalog_products(article, category, product_url)
  values (p_article, p_category, p_url) returning id into product_id;
  return product_id;
end;
$$;
revoke all on function public.local_create_product(text,text,text,text) from public, anon, authenticated;
grant execute on function public.local_create_product(text,text,text,text) to service_role;
