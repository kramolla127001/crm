import { useState, type FormEvent } from "react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { DialogContent, DialogHeader, DialogTitle, DialogFooter } from "@/components/ui/dialog";
import { gateway } from "@/lib/local-client";
import { CatalogPicker } from "@/components/catalog-picker";

type CatalogCategory = { code: string; name_ru: string | null };
const searchCategories = (query: string) =>
  gateway<CatalogCategory[]>("category_suggest", { query });

export function CreateProductDialog({saving, setSaving, onCreated}: {
  saving: boolean;
  setSaving: (value: boolean) => void;
  onCreated: (article: string) => void;
}) {
  const [category, setCategory] = useState<CatalogCategory | null>(null);
  const [categoryText, setCategoryText] = useState("");
  const [error, setError] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (saving) return;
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
      await gateway("product_create", {
        article,
        category: category.code,
        product_url: String(values.get("product_url")).trim(),
      });
      onCreated(article);
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Не удалось добавить товар.");
    } finally {
      setSaving(false);
    }
  }

  return <DialogContent aria-describedby={undefined}>
    <DialogHeader><DialogTitle>Создать товар</DialogTitle></DialogHeader>
    <form onSubmit={submit} className="space-y-4">
      <label className="block space-y-1"><span>Артикул</span>
        <Input name="article" required maxLength={100} /></label>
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
        <Input name="product_url" type="url" required pattern="https?://.+" maxLength={2048} placeholder="https://" /></label>
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      <DialogFooter>
        <Button type="submit" disabled={saving}>{saving ? "Сохранение…" : "Создать товар"}</Button>
      </DialogFooter>
    </form>
  </DialogContent>;
}
