-- Keep category codes stable for existing task workflows and imports.
lock table public.catalog_products in share row exclusive mode;
create table public.catalog_categories (
  code text primary key,
  name_ru text check (name_ru is null or btrim(name_ru) <> '')
);
alter table public.catalog_categories enable row level security;
revoke all on public.catalog_categories from public, anon, authenticated;
grant select on public.catalog_categories to service_role;

do $$
begin
  if exists (select category from public.catalog_products group by category
             having count(distinct nullif(btrim(category_ru), '')) > 1) then
    raise exception 'У одного кода категории разные переводы. Остановлена миграция.';
  end if;
end $$;

insert into public.catalog_categories(code,name_ru)
select category, coalesce(max(nullif(btrim(category_ru),'')),
       case when category ~ '[А-Яа-яЁё]' then category end)
from public.catalog_products group by category;

insert into public.catalog_categories as c(code,name_ru)
values ('Dress','Платье'),('Jeans','Джинсы'),('Shorts','Шорты'),('Skirt','Юбка')
on conflict (code) do update set name_ru=coalesce(c.name_ru,excluded.name_ru);

alter table public.catalog_products
  add constraint catalog_products_category_fkey foreign key(category)
    references public.catalog_categories(code) on update cascade,
  drop column category_ru;

create function public.local_category_suggestions(p_token text, p_query text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  actor uuid := private.local_actor(p_token);
  term text := lower(btrim(coalesce(p_query,'')));
begin
  if actor is null then raise exception 'Сессия истекла' using errcode='28000'; end if;
  if not coalesce(private.has_permission(actor,'tasks.create'),false) then
    raise exception 'Нет прав на добавление товаров' using errcode='42501';
  end if;
  if length(term)>200 then raise exception 'Слишком длинный запрос' using errcode='22023'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(c) order by c.name_ru,c.code),'[]'::jsonb)
          from (select code,name_ru from public.catalog_categories
                where strpos(lower(code),term)>0 or strpos(lower(name_ru),term)>0
                order by name_ru,code limit 50) c);
end $$;
revoke all on function public.local_category_suggestions(text,text) from public,anon,authenticated;
grant execute on function public.local_category_suggestions(text,text) to service_role;
