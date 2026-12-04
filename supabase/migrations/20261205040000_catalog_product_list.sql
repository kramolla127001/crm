create function public.local_catalog_product_list(p_token text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor uuid := private.local_actor(p_token);
begin
  if actor is null then raise exception 'Сессия истекла' using errcode='28000'; end if;
  if not coalesce(private.has_permission(actor,'tasks.create'),false) then
    raise exception 'Нет доступа к каталогу' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'article',p.article,'category',coalesce(c.name_ru,p.category),
    'product_url',p.product_url,'active',p.active
  ) order by p.created_at desc,p.id),'[]'::jsonb)
  from public.catalog_products p join public.catalog_categories c on c.code=p.category);
end $$;
revoke all on function public.local_catalog_product_list(text) from public,anon,authenticated;
grant execute on function public.local_catalog_product_list(text) to service_role;
