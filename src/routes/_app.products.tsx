import { createFileRoute } from "@tanstack/react-router";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Dialog, DialogTrigger } from "@/components/ui/dialog";
import { CreateProductDialog } from "@/components/products/create-product-dialog";
import { useMe } from "@/hooks/use-auth";
import { gateway } from "@/lib/local-client";
import { canCreateTask } from "@/lib/permissions";

type Product = { id: string; article: string; category: string; product_url: string; active: boolean };

export const Route = createFileRoute("/_app/products")({ component: Products });

function Products() {
  const me = useMe();
  const allowed = canCreateTask(me);
  const cache = useQueryClient();
  const queryKey = ["catalog-products", me?.id];
  const products = useQuery({ queryKey, enabled: allowed, queryFn: () => gateway<Product[]>("product_list") });
  const [open, setOpen] = useState(false);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState("");

  function created(article: string) {
    setOpen(false);
    setNotice(`Товар «${article}» создан.`);
    void cache.invalidateQueries({ queryKey });
  }

  return <section className="mx-auto w-full max-w-6xl space-y-5 p-4 md:p-8">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <h1 className="text-2xl font-semibold">Товары</h1>
      {allowed && <Dialog open={open} onOpenChange={next => { if (!saving) { setOpen(next); setNotice(""); } }}>
        <DialogTrigger asChild><Button>Создать товар</Button></DialogTrigger>
        {open && <CreateProductDialog saving={saving} setSaving={setSaving} onCreated={created} />}
      </Dialog>}
    </div>
    {notice && <p role="status" className="text-sm">{notice}</p>}
    {!allowed ? <p>Нет доступа к каталогу.</p> :
      <div className="overflow-x-auto rounded-lg border bg-card">
        <table className="w-full text-left text-sm">
          <thead className="border-b bg-muted/50"><tr>
            {["Артикул", "Категория", "Ссылка на товар", "Статус"].map(title =>
              <th key={title} scope="col" className="px-4 py-3 font-medium">{title}</th>)}
          </tr></thead>
          <tbody>
            {products.data?.map(product => <tr key={product.id} className="border-b last:border-0">
              <td className="px-4 py-3 font-medium">{product.article}</td>
              <td className="px-4 py-3">{product.category}</td>
              <td className="px-4 py-3"><a className="underline" href={product.product_url} target="_blank" rel="noreferrer">Открыть</a></td>
              <td className="px-4 py-3">{product.active ? "Активен" : "Неактивен"}</td>
            </tr>)}
            {(products.isError || !products.data?.length) && <tr><td colSpan={4} className="px-4 py-6 text-center">
              {products.isError ? <><span role="alert">Не удалось загрузить товары. </span>
                <Button variant="outline" onClick={() => void products.refetch()}>Повторить</Button></> :
                products.isPending ? "Загрузка…" : "Пока нет товаров."}
            </td></tr>}
          </tbody>
        </table>
      </div>}
  </section>;
}
