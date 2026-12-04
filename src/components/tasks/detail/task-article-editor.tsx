import { useState } from "react";
import { Loader2, Pencil } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { toast } from "@/lib/toast";
import { taskErrorMessage } from "@/lib/task-errors";

/** Edit the product article directly in the task's Details row. */
export function TaskArticleEditor({
 value, editable, disabled = false, onSave, taskNumber,
}: {
 value: string | null | undefined;
 editable: boolean;
 disabled?: boolean;
 onSave: (nextValue: string) => Promise<void>;
 taskNumber?: number;
}) {
 const [editing, setEditing] = useState(false);
 const [draft, setDraft] = useState("");
 const [saving, setSaving] = useState(false);


 const begin = () => {
  setDraft(value ?? "");

  setEditing(true);
 };
 const cancel = () => {
  if (saving) return;
  setEditing(false);

 };
 const save = async () => {
  if (saving || disabled) return;
  // Preserve the existing task editor's whitespace handling.
  const next = draft.trim();
  if (next === (value ?? "").trim()) {
   setEditing(false);
   return;
  }
  setSaving(true);

  try {
   await onSave(next);
   setEditing(false);
  } catch (cause) {
   // A rejected request must not discard the user's changes.
   toast.error(taskErrorMessage(taskNumber, cause instanceof Error ? cause.message : "Не удалось сохранить артикул"));
  } finally {
   setSaving(false);
  }
 };

 return editing ? (
  <div className="min-w-0 space-y-2">
   <div className="relative min-w-0">
    <Input autoFocus type="text" aria-label="Артикул товара"
     aria-busy={saving}
     className="pr-10"
     placeholder="Введите артикул"
     value={draft}
     disabled={saving}
     onChange={event => setDraft(event.target.value)}
     onKeyDown={event => {
      if (event.key === "Escape") {
       event.preventDefault();
       event.stopPropagation();
       cancel();
      } else if (event.key === "Enter") {
       event.preventDefault();
       void save();
      }
     }}
    />
    {saving && <span role="status" aria-label="Сохранение артикула"
     className="pointer-events-none absolute inset-y-0 right-3 flex items-center">
     <Loader2 aria-hidden="true" className="size-4 animate-spin text-muted-foreground"/>
    </span>}
   </div>

   {!saving && <div className="flex flex-wrap items-center gap-1.5">
    <Button type="button" size="sm" disabled={disabled}
     onClick={() => {void save();}}>
     Сохранить
    </Button>
    <Button type="button" size="sm" variant="outline"
     onClick={cancel}>Отмена</Button>
   </div>}
  </div>
 ) : (
  <div className="flex min-w-0 w-full items-start justify-between gap-1.5">
   <span className="min-w-0 flex-1 break-words">{value || "—"}</span>
   {editable && <button type="button" onClick={begin} disabled={disabled}
    aria-label="Редактировать поле «Артикул»" title="Изменить: Артикул"
    className="flex size-7 shrink-0 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-50">
    <Pencil className="size-3.5" aria-hidden="true"/>
   </button>}
  </div>
 );
}
