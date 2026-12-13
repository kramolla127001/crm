import type { CatalogRow } from "@/lib/api/catalog";
import { useState, type FormEvent } from "react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { DialogContent, DialogHeader, DialogTitle, DialogFooter } from "@/components/ui/dialog";
import { gateway } from "@/lib/local-client";
import { CatalogPicker } from "@/components/catalog-picker";

type CatalogCategory = { code: string; name_ru: string | null };
const searchCategories = (query: string) =>
  gateway<CatalogCategory[]>("category_suggest", { query });

export function ProductDialog({product, saving, disabled=false, stale=false, setSaving, onSaved}: {
  product?: CatalogRow;
  saving: boolean;
  disabled?: boolean;
  stale?: boolean;
  setSaving: (value: boolean) => void;
  onSaved: (article: string) => void;
}) {
  const [category, setCategory] = useState<CatalogCategory | null>(product ? {code:product.category_code,name_ru:product.category} : null);
  const [categoryText, setCategoryText] = useState(product?.category ?? "");
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (saving||disabled) return;
    if (!category) {

      setError("Выберите категорию из списка подсказок.");
      return;
    }
    const form = event.currentTarget;
    const values = new FormData(form);
    const article = String(values.get("article")).trim();
    setError("");

    setSaving(true);
    try {
      await gateway(product ? "product_update" : "product_create", {
        ...(product ? {id:product.id, updated_at:product.updated_at, active:values.has("active")} : {}),
        article,
        category: category.code,
        product_url: String(values.get("product_url")).trim(),
      });
      onSaved(article);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Не удалось сохранить товар.");
    } finally {
      setSaving(false);
    }
  }

  return <DialogContent aria-describedby={undefined}>
    <DialogHeader><DialogTitle>{product ? "Редактировать товар" : "Создать товар"}</DialogTitle></DialogHeader>
    <form onSubmit={submit} className="space-y-4">
      {stale&&<p role="alert" className="text-sm text-destructive">Товар изменился. Закройте окно и откройте актуальную запись.</p>}
      <fieldset disabled={disabled||saving} className="space-y-4">
      <label className="block space-y-1"><span>Артикул</span>
        <Input name="article" defaultValue={product?.article} required maxLength={100} /></label>
      <div className="space-y-1">
        <label htmlFor="product-category">Категория</label>
        <CatalogPicker id="product-category" value={categoryText} disabled={saving}
          placeholder="Название или код категории" maxLength={200} search={searchCategories}
          itemKey={item=>item.code} label={item=>item.name_ru ?? item.code}
          detail={item=>item.name_ru ? item.code : ""}
          onChange={text=>{setCategoryText(text); setCategory(null);}}
          onSelect={item=>{setCategory(item); setCategoryText(item.name_ru ?? item.code);}} />
      </div>
      <label className="block space-y-1"><span>Ссылка на товар</span>
        <Input name="product_url" defaultValue={product?.product_url} type="url" required pattern="https?://.+" maxLength={2048} placeholder="https://" /></label>
      {product && <label className="flex items-center gap-2"><input type="checkbox" name="active" defaultChecked={product.active} />Активен</label>}
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      </fieldset>
      <DialogFooter>
        <Button type="submit" disabled={saving||disabled}>{saving ? "Сохранение…" : product ? "Сохранить" : "Создать товар"}</Button>
      </DialogFooter>
    </form>
  </DialogContent>;
}
