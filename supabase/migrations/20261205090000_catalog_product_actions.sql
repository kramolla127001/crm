create or replace function public.local_catalog_product_list(p_token text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid := private.local_actor(p_token);
begin
  if actor is null then raise exception 'Сессия истекла' using errcode='28000'; end if;
  if not coalesce(private.has_permission(actor,'tasks.create'),false) then
    raise exception 'Нет доступа к каталогу' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'article',p.article,'category',coalesce(c.name_ru,p.category),
    'category_code',p.category,'updated_at',p.updated_at,'product_url',p.product_url,'active',p.active
  ) order by p.created_at desc,p.id),'[]'::jsonb)
  from public.catalog_products p join public.catalog_categories c on c.code=p.category);
end $$;
revoke all on function public.local_catalog_product_list(text) from public,anon,authenticated;
grant execute on function public.local_catalog_product_list(text) to service_role;

create or replace function public.local_update_product(p_token text, p_id uuid, p_version timestamptz, p_active boolean, p_article text, p_category text, p_url text)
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
  update public.catalog_products set article=p_article, category=p_category,
    product_url=p_url, active=p_active
    where id=p_id and updated_at=p_version returning id into product_id;
  if not found then raise exception 'Товар изменён или удалён' using errcode='40001'; end if;
  return product_id;
end;
$$;
revoke all on function public.local_update_product(text,uuid,timestamptz,boolean,text,text,text) from public, anon, authenticated;
grant execute on function public.local_update_product(text,uuid,timestamptz,boolean,text,text,text) to service_role;

create function public.local_delete_product(p_token text, p_id uuid, p_version timestamptz)
returns void language plpgsql security definer set search_path='' as $$
declare actor uuid := private.local_actor(p_token);
begin
  if actor is null then raise exception 'Сессия истекла' using errcode='28000'; end if;
  if not coalesce(private.has_permission(actor,'tasks.create'),false) then
    raise exception 'Нет доступа к каталогу' using errcode='42501';
  end if;
  delete from public.catalog_products where id=p_id and updated_at=p_version;
  if not found then raise exception 'Товар изменён или удалён' using errcode='40001'; end if;
end $$;
revoke all on function public.local_delete_product(text,uuid,timestamptz) from public,anon,authenticated;
grant execute on function public.local_delete_product(text,uuid,timestamptz) to service_role;
