import { useState } from "react";
import { Trash2 } from "lucide-react";
import { useCategories } from "@/hooks/use-data";
import { useMe } from "@/hooks/use-auth";
import { useQueryClient } from "@tanstack/react-query";
import { saveCategory, deleteCategory, qk } from "@/lib/api";
import { LoadingState, ErrorState } from "@/components/common";
import { Button } from "@/components/ui/button";
import { EntityFormDialog } from "@/components/ui/entity-form-dialog";
import { AlertDialog, AlertDialogContent, AlertDialogHeader, AlertDialogTitle, AlertDialogDescription, AlertDialogFooter, AlertDialogCancel } from "@/components/ui/alert-dialog";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "@/lib/toast";
import { hasPermission } from "@/lib/permissions";
import type { Category } from "@/lib/types";

export function CategoriesPanel() {
  const me = useMe();
  const q = useCategories();
  const qc = useQueryClient();
  const [editing, setEditing] = useState<Partial<Category> | null>(null);
  const [busy, setBusy] = useState(false);
  const [deleting, setDeleting] = useState<Category | null>(null);
  const [deleteBusy, setDeleteBusy] = useState(false);
  const manageAll = hasPermission(me, "categories.manage");
  const canCreate = manageAll || hasPermission(me, "categories.create");
  const categoryFields = {
    name: "categories.edit_name", description: "categories.edit_description",
    instructions: "categories.edit_instructions", deadline_days: "categories.edit_deadline",
    route: "categories.edit_route", active: "categories.set_active",
  } as const;
  const canEdit = manageAll || Object.values(categoryFields).some(key=>hasPermission(me,key));
  const canDelete = manageAll || hasPermission(me, "categories.delete");
  const canOpen = canEdit || canDelete;
  const canEditField = (field:keyof typeof categoryFields) =>
    !editing?.id || manageAll || hasPermission(me,categoryFields[field]);

  const confirmDelete = (category: Category) => {
    if (!canDelete || busy || deleteBusy) return;

    setDeleting(category);
  };

  const performDelete = async () => {
    if (!deleting || !canDelete || deleteBusy) return;
    setDeleteBusy(true);

    try {
      await deleteCategory(deleting.id);
      await Promise.all([
        qc.invalidateQueries({ queryKey: qk.categories }),
        qc.invalidateQueries({ queryKey: qk.tasks }),
      ]);
      if (editing?.id === deleting.id) setEditing(null);
      setDeleting(null);
      toast.success(`Категория «${deleting.name}» удалена из справочника. В старых заявках она сохранена.`);
    } catch (error) {
      const message = error instanceof Error ? error.message : "Не удалось удалить категорию";

      toast.error(message);
    } finally {
      setDeleteBusy(false);
    }
  };

  const create = () => setEditing({
    name: "", description: "", instructions: "", deadline_days: 2,
    route: "testing", active: true,
  });

  const save = async () => {
    if (!(editing?.id ? canEdit : canCreate)) return;
    if (!editing?.name?.trim() || !editing?.route || !(Number(editing.deadline_days) > 0)) {
      toast.error("Заполните название, маршрут и норматив");
      return;
    }
    setBusy(true);
    try {
      await saveCategory({
        ...editing,
        name: editing.name.trim(),
        deadline_days: Number(editing.deadline_days),
      });
      await qc.invalidateQueries({ queryKey: qk.categories });
      setEditing(null);
      toast.success("Категория сохранена. Существующие дедлайны не меняются.");
    } catch (error) {
      toast.error(error instanceof Error ? error.message : "Ошибка сохранения категории");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="flex h-full min-h-0 min-w-0 flex-col gap-4">
      <div className="flex shrink-0 flex-wrap items-center justify-between gap-3">
        <div>
          <h2 className="text-lg font-semibold">Категории</h2>

        </div>
        {canCreate && <Button onClick={create}>Добавить категорию</Button>}
      </div>

      <div className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden rounded-lg border bg-card">
        {q.isPending ? <LoadingState label="Загружаем категории…" /> :
          q.error ? <ErrorState error={q.error} onRetry={() => q.refetch()} /> : (
            <div className="min-h-0 min-w-0 flex-1 overflow-auto">
              <table className="w-full min-w-[52rem] caption-bottom text-sm">
                <TableHeader className="sticky top-0 z-10 bg-card">
                  <TableRow className="bg-muted/40 hover:bg-muted/40">
                    <TableHead>Название</TableHead>
                    <TableHead>Описание</TableHead>
                    <TableHead>Маршрут</TableHead>
                    <TableHead>Норматив</TableHead>
                    <TableHead>Статус</TableHead>
                    <TableHead className="w-24 text-right"><span className="sr-only">Действия с категорией</span></TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {q.list.length === 0 ? (
                    <TableRow>
                      <TableCell colSpan={6} className="py-12 text-center text-sm text-muted-foreground">
                        Категорий пока нет
                      </TableCell>
                    </TableRow>
                  ) : q.list.map((category) => (
                    <TableRow
                      key={category.id}
                      tabIndex={canOpen ? 0 : undefined}
                      title={canOpen ? "Нажмите, чтобы открыть категорию" : undefined}
                      aria-label={canOpen ? `Редактировать категорию ${category.name}` : undefined}
                      onClick={canOpen ? () => setEditing({ ...category }) : undefined}
                      onKeyDown={canOpen ? (event) => {
                        if (event.key === "Enter" || event.key === " ") {
                          event.preventDefault();
                          setEditing({ ...category });
                        }
                      } : undefined}
                      className={canOpen
                        ? "group cursor-pointer hover:bg-accent/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring"
                        : undefined}
                    >
                      <TableCell className="font-medium">{category.name}</TableCell>
                      <TableCell className="max-w-72 truncate text-muted-foreground" title={category.description || undefined}>
                        {category.description || "—"}
                      </TableCell>
                      <TableCell className="whitespace-nowrap">
                        {category.route === "testing" ? "Тестирование" : "Дизайн"}
                      </TableCell>
                      <TableCell className="whitespace-nowrap">{category.deadline_days} дн.</TableCell>
                      <TableCell>
                        <span className={category.active ? "text-tone-success" : "text-muted-foreground"}>
                          {category.active ? "Активна" : "Отключена"}
                        </span>
                      </TableCell>
                      <TableCell className="text-right">
                        {canDelete && <div className="flex items-center justify-end gap-1">
                          <Button
                            type="button"
                            variant="ghost"
                            size="icon"
                            disabled={busy || deleteBusy}
                            aria-label={`Удалить категорию ${category.name}`}
                            title={`Удалить категорию «${category.name}»`}
                            className="text-muted-foreground hover:bg-destructive/10 hover:text-destructive"
                            onClick={(event) => {
                              event.stopPropagation();
                              confirmDelete(category);
                            }}
                            onKeyDown={(event) => event.stopPropagation()}
                          >
                            <Trash2 className="size-4" />
                          </Button>
                        </div>}
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </table>
            </div>
          )}
        <div className="shrink-0 border-t px-4 py-2 text-xs text-muted-foreground">
          Всего категорий: {q.list.length}

        </div>
      </div>

      <EntityFormDialog
        open={!!editing && (editing.id ? canOpen : canCreate)}
        onOpenChange={(open) => { if (!open && !busy) setEditing(null); }}
        busy={busy || deleteBusy}
        title={editing?.id ? "Редактирование категории" : "Новая категория"}

        footer={<>
          {editing?.id && canDelete && <Button
            type="button"
            variant="destructive"
            disabled={busy || deleteBusy}
            onClick={() => {
              const category = q.list.find((item) => item.id === editing.id);
              if (category) confirmDelete(category);
            }}
          >
            Удалить
          </Button>}
          <Button variant="outline" disabled={busy || deleteBusy} onClick={() => setEditing(null)}>Отмена</Button>
          {(editing?.id ? canEdit : canCreate) && <Button type="submit" form="category-form" disabled={busy || deleteBusy}>Сохранить</Button>}
        </>}
      >
        {editing && <form id="category-form" className="space-y-4" onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}>
          <label className="block space-y-1 text-sm">Название
            <Input required disabled={!canEditField("name")} value={editing.name ?? ""} onChange={(event) => setEditing({ ...editing, name: event.target.value })} />
          </label>
          <label className="block space-y-1 text-sm">Описание
            <Textarea disabled={!canEditField("description")} value={editing.description ?? ""} onChange={(event) => setEditing({ ...editing, description: event.target.value })} />
          </label>
          <label className="block space-y-1 text-sm">Инструкция
            <Textarea disabled={!canEditField("instructions")} value={editing.instructions ?? ""} onChange={(event) => setEditing({ ...editing, instructions: event.target.value })} />
          </label>
          <label className="block space-y-1 text-sm">Норматив (дней)
            <Input required disabled={!canEditField("deadline_days")} type="number" min="1" max="365" value={editing.deadline_days ?? 2}
              onChange={(event) => setEditing({ ...editing, deadline_days: Number(event.target.value) })} />
          </label>
          <label className="block space-y-1 text-sm">Маршрут
            <select disabled={!canEditField("route")} className="block w-full rounded-md border bg-background p-2"
              value={editing.route ?? "testing"}
              onChange={(event) => setEditing({ ...editing, route: event.target.value as Category["route"] })}>
              <option value="testing">Тестирование</option>
              <option value="design">Дизайн</option>
            </select>
          </label>
          <label className="flex items-center gap-2 text-sm">
            <input type="checkbox" disabled={!canEditField("active")} checked={editing.active ?? true}
              onChange={(event) => setEditing({ ...editing, active: event.target.checked })} />Активна
          </label>
        </form>}
      </EntityFormDialog>

      <AlertDialog
        open={!!deleting}
        onOpenChange={(open) => {
          if (!open && !deleteBusy) {
            setDeleting(null);

          }
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Удалить категорию «{deleting?.name}»?</AlertDialogTitle>
            <AlertDialogDescription>
              Категория станет недоступна для новых заявок. В ранее созданных заявках категория останется; их история не изменится.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={deleteBusy}>Отмена</AlertDialogCancel>
            <Button type="button" variant="destructive" disabled={deleteBusy} onClick={() => { void performDelete(); }}>
              {deleteBusy ? "Удаление…" : "Удалить категорию"}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
