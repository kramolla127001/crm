import { useState } from "react";
import { Loader2, Pencil } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import { toast } from "@/lib/toast";
import { taskErrorMessage } from "@/lib/task-errors";

export function TaskDescription({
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


 const startEdit = () => {
  setDraft(value ?? "");

  setEditing(true);
 };
 const cancel = () => {
  if (saving) return;
  setEditing(false);

 };
 const save = async () => {
  if (saving || disabled) return;
  if (draft === (value ?? "")) {
   setEditing(false);
   return;
  }
  setSaving(true);

  try {
   await onSave(draft);
   setEditing(false);
  } catch (cause) {
   // Preserve the draft if a permission check, network request or version check fails.
   toast.error(taskErrorMessage(taskNumber, cause instanceof Error ? cause.message : "Не удалось сохранить описание"));
  } finally {
   setSaving(false);
  }
 };

 return (
  <>
   <div className="flex items-center gap-1.5">
    <h2 id="task-description-title" className="text-sm font-semibold">Описание</h2>
    {editable && !editing && (
     <button type="button" onClick={startEdit} disabled={disabled}
      title="Изменить: Описание" aria-label="Редактировать поле «Описание»"
      className="inline-flex size-7 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-50">
      <Pencil className="size-3.5" aria-hidden="true"/>
     </button>
    )}
   </div>
   {editing ? (
    <div className="space-y-2">
     <div className="relative min-w-0">
      <Textarea
       autoFocus
       aria-label="Описание заявки"
       aria-busy={saving}
       className="pr-10"
       placeholder="Введите описание заявки…"
       rows={3}
       value={draft}
       onChange={event => setDraft(event.target.value)}
       onKeyDown={event => {
        if (event.key === "Escape") {
         event.preventDefault();
         event.stopPropagation();
         cancel();
        } else if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) {
         event.preventDefault();
         void save();
        }
       }}
       disabled={saving}
      />
      {saving && <span role="status" aria-label="Сохранение описания"
       className="pointer-events-none absolute right-3 top-3 flex items-center">
       <Loader2 aria-hidden="true" className="size-4 animate-spin text-muted-foreground"/>
      </span>}
     </div>
     {!saving && <div className="flex flex-wrap items-center gap-2">
      <Button type="button" size="sm" disabled={disabled} onClick={() => { void save(); }}>
       Сохранить
      </Button>
      <Button type="button" size="sm" variant="outline" onClick={cancel}>
       Отмена
      </Button>
     </div>}
    </div>
   ) : (
    <p className="whitespace-pre-wrap break-words text-sm leading-relaxed">
     {value?.trim() ? value : <span className="text-muted-foreground">Описание не заполнено</span>}
    </p>
   )}
  </>
 );
}
