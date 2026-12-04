import { createFileRoute } from "@tanstack/react-router";
import { useState, type FormEvent } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { useMe } from "@/hooks/use-auth";
import { gateway } from "@/lib/local-client";
import { canCreateTask } from "@/lib/permissions";

export const Route = createFileRoute("/_app/products")({ component: Products });

function Products() {
  const me = useMe();
  const cache = useQueryClient();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (saving) return;
    const form = event.currentTarget;
    const values = new FormData(form);
    const article = String(values.get("article")).trim();
    setError("");
    setNotice("");
    setSaving(true);
    try {
      await gateway("product_create", {
        article,
        category: String(values.get("category")).trim(),
        product_url: String(values.get("product_url")).trim(),
      });
      form.reset();
      setNotice(`Товар «${article}» добавлен.`);
      void cache.invalidateQueries({ queryKey: ["product-suggestions"] });
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : "Не удалось добавить товар.");
    } finally {
      setSaving(false);
    }
  }

  return <section className="mx-auto w-full max-w-2xl space-y-6 p-4 md:p-8">
    <h1 className="text-2xl font-semibold">Товары</h1>
    {canCreateTask(me) ? <form onSubmit={submit} className="space-y-4 rounded-lg border bg-card p-5">
      <h2 className="text-lg font-medium">Добавить товар</h2>
      <label className="block space-y-1"><span>Артикул</span>
        <Input name="article" required maxLength={100} /></label>
      <label className="block space-y-1"><span>Категория</span>
        <Input name="category" required maxLength={200} /></label>
      <label className="block space-y-1"><span>Ссылка на товар</span>
        <Input name="product_url" type="url" required pattern="https?://.+" maxLength={2048} placeholder="https://" /></label>
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      {notice && <p role="status" className="text-sm">{notice}</p>}
      <Button type="submit" disabled={saving}>{saving ? "Сохранение…" : "Добавить товар"}</Button>
    </form> : <p>Нет прав на добавление товаров.</p>}
  </section>;
}
