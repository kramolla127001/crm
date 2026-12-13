import { Pencil, X } from "lucide-react";
import type { CatalogRow } from "@/lib/api/catalog";
import { AlertDialog, AlertDialogContent, AlertDialogTitle, AlertDialogDescription, AlertDialogFooter, AlertDialogCancel } from "@/components/ui/alert-dialog";
import { createFileRoute } from "@tanstack/react-router";
import { toast } from "@/lib/toast";
import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Dialog, DialogTrigger } from "@/components/ui/dialog";
import { ProductDialog } from "@/components/products/create-product-dialog";
import { useMe } from "@/hooks/use-auth";
import { gateway } from "@/lib/local-client";
import { hasPermission } from "@/lib/permissions";
import {requestAccessRefresh} from "@/lib/request-access-refresh";


export const Route = createFileRoute("/_app/products")({ component: Products });

function Products() {
  const me = useMe();
  const allowed = hasPermission(me, "catalog.view");
  const canCreate = allowed && hasPermission(me, "catalog.create");
  const canEdit = allowed && hasPermission(me, "catalog.edit");
  const canDelete = allowed && hasPermission(me, "catalog.delete");
  const cache = useQueryClient();
  const queryKey = ["catalog-products", me?.id];
  const products = useQuery({ queryKey, enabled: allowed, queryFn: () => gateway<CatalogRow[]>("product_list"),...requestAccessRefresh });
  const [open, setOpen] = useState(false);
  const [saving, setSaving] = useState(false);

  const [editing, setEditing] = useState<CatalogRow>();
  const [removing, setRemoving] = useState<CatalogRow>();
  const [deleteError, setDeleteError] = useState("");
  const fresh=!products.isError&&!products.isFetching&&products.isFetchedAfterMount&&!!products.data;
  const editingCurrent=!editing||!!products.data?.some(p=>p.id===editing.id&&p.updated_at===editing.updated_at);
  const removingCurrent=!removing||!!products.data?.some(p=>p.id===removing.id&&p.updated_at===removing.updated_at);
  async function remove() {
    if (!canDelete || !removing || saving || !fresh || !removingCurrent) return;
    setSaving(true);
    try {
      await gateway("product_delete", {id:removing.id, updated_at:removing.updated_at});
      toast.success(`Товар «${removing.article}» удалён.`);
      setRemoving(undefined);
      void cache.invalidateQueries({queryKey});
    } catch (reason) {
      setDeleteError(reason instanceof Error ? reason.message : "Не удалось удалить товар.");
    } finally { setSaving(false); }
  }

  function saved(article: string) {
    setOpen(false);
    toast.success(`Товар «${article}» ${editing ? "обновлён" : "создан"}.`);
    void cache.invalidateQueries({ queryKey });
  }

  return <section className="mx-auto w-full max-w-6xl space-y-5 p-4 md:p-8">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <h1 className="text-2xl font-semibold">Товары</h1>
      {!products.isError&&(canCreate || canEdit) && <Dialog open={open} onOpenChange={next => { if (!saving) { setEditing(undefined); setOpen(next); } }}>
        {canCreate && <DialogTrigger asChild><Button disabled={!fresh}>Создать товар</Button></DialogTrigger>}
        {open && (editing ? canEdit : canCreate) && <ProductDialog {...(editing !== undefined ? { product: editing } : {})} saving={saving} disabled={!fresh||!editingCurrent} stale={!editingCurrent} setSaving={setSaving} onSaved={saved} />}
      </Dialog>}
    </div>
    <AlertDialog open={!products.isError&&canDelete && !!removing} onOpenChange={next => { if (!next && !saving) setRemoving(undefined); }}>
      <AlertDialogContent>
        <AlertDialogTitle>Удалить товар «{removing?.article}»?</AlertDialogTitle>
        <AlertDialogDescription>Товар будет удалён из каталога.</AlertDialogDescription>
        {!removingCurrent&&<p role="alert" className="text-sm text-destructive">Товар изменился. Закройте окно и выберите актуальную запись.</p>}
        {deleteError && <p role="alert" className="text-sm text-destructive">{deleteError}</p>}
        <AlertDialogFooter><AlertDialogCancel disabled={saving}>Отмена</AlertDialogCancel>
          <Button variant="destructive" disabled={saving||!fresh||!removingCurrent} onClick={remove}>{saving ? "Удаление…" : "Удалить"}</Button>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
    {!allowed ? <p>Нет доступа к каталогу.</p> :
      <div className="overflow-x-auto rounded-lg border bg-card">
        <table className="w-full text-left text-sm">
          <thead className="border-b bg-muted/50"><tr>
            {["Артикул", "Категория", "Ссылка на товар", "Статус"].map(title =>
              <th key={title} scope="col" className="px-4 py-3 font-medium">{title}</th>)}
            <th scope="col"><span className="sr-only">Действия</span></th>
          </tr></thead>
          <tbody>
            {fresh && products.data?.map(product => <tr key={product.id} className={product.active
              ? "border-b bg-success/5 last:border-0"
              : "border-b bg-muted text-muted-foreground last:border-0"}>
              <td className="px-4 py-3 font-medium">{product.article}</td>
              <td className="px-4 py-3">{product.category}</td>
              <td className="px-4 py-3"><a className="underline" href={product.product_url} target="_blank" rel="noreferrer">Открыть</a></td>
              <td className="px-4 py-3">
                <span className="inline-flex items-center gap-2 whitespace-nowrap">
                  <span aria-hidden="true" className={product.active
                    ? "size-2 rounded-full bg-success"
                    : "size-2 rounded-full border border-current"} />
                  {product.active ? "Активен" : "Неактивен"}
                </span>
              </td>
              <td className="px-2 py-1"><div className="flex justify-end">
                {canEdit && <Button variant="ghost" size="icon" title="Редактировать" aria-label={`Редактировать ${product.article}`}
                  onClick={() => {setEditing(product); setOpen(true);}}><Pencil /></Button>}
                {canDelete && <Button variant="ghost" size="icon" title="Удалить" aria-label={`Удалить ${product.article}`}
                  onClick={() => {setRemoving(product); setDeleteError("");}}><X /></Button>}
              </div></td>
            </tr>)}
            {(!fresh || !products.data?.length) && <tr><td colSpan={5} className="px-4 py-6 text-center">
              {products.isError ? <><span role="alert">Не удалось загрузить товары. </span>
                <Button variant="outline" onClick={() => void products.refetch()}>Повторить</Button></> :
                !fresh ? "Обновляем каталог…" : "Пока нет товаров."}
            </td></tr>}
          </tbody>
        </table>
      </div>}
  </section>;
}
