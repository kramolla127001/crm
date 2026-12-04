import { useState } from "react";
import { ExternalLink, Loader2, Pencil } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { toast } from "@/lib/toast";
import { taskErrorMessage } from "@/lib/task-errors";

export function TaskProductUrl({
 value, editable, disabled = false, onSave, taskNumber, hideLabel = false,
}: {
 value: string | null | undefined;
 editable: boolean;
 disabled?: boolean;
 onSave: (nextValue: string) => Promise<void>;
 taskNumber?: number;
 /** The details rail already renders its own "Товар" field label. */
 hideLabel?: boolean;
}) {
 const [editing, setEditing] = useState(false);
 const [draft, setDraft] = useState("");
 const [saving, setSaving] = useState(false);
 const [error, setError] = useState<string | null>(null);

 const startEdit = () => {
  setDraft(value ?? "");
  setError(null);
  setEditing(true);
 };
 const cancel = () => {
  if (saving) return;
  setEditing(false);
  setError(null);
 };
 const save = async () => {
  if (saving || disabled) return;
  const next = draft.trim();
  if (next === (value ?? "").trim()) {
   setEditing(false);
   return;
  }
  // Match the existing task editor: empty is permitted, other values must be
  // HTTP(S) URLs. A parsed URL also rejects malformed links.
  if (next) {
   try {
    const parsed = new URL(next);
    if (!["http:", "https:"].includes(parsed.protocol) || !parsed.hostname) {
     throw new Error("Unsupported scheme");
    }
   } catch {
    setError("Укажите корректную ссылку, начинающуюся с http:// или https://");
    return;
   }
  }
  setSaving(true);
  setError(null);
  try {
   await onSave(next);
   setEditing(false);
  } catch (cause) {
   // Keep the draft when permissions, concurrency or the network reject the save.
   toast.error(taskErrorMessage(taskNumber, cause instanceof Error ? cause.message : "Не удалось сохранить ссылку на товар"));
  } finally {
   setSaving(false);
  }
 };

 return (
  <div className="space-y-2">
   <div className="flex flex-wrap items-center gap-1.5 text-sm">
    {!hideLabel && <span className="text-muted-foreground">Товар:</span>}
    {!editing && (
     value
      ? <a href={value} rel="noopener noreferrer" target="_blank"
         className="inline-flex min-w-0 items-center gap-1 break-all text-primary underline">
         Открыть товар <ExternalLink className="size-3 shrink-0" aria-hidden="true"/>
        </a>
      : <span className="text-muted-foreground">—</span>
    )}
    {editable && !editing && (
     <button type="button" onClick={startEdit} disabled={disabled}
      title="Изменить: Ссылка на товар" aria-label="Редактировать поле «Ссылка на товар»"
      className="inline-flex size-7 shrink-0 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-50">
      <Pencil className="size-3.5" aria-hidden="true"/>
     </button>
    )}
   </div>
   {editing && (
    <div className="space-y-2">
     <div className="relative min-w-0">
      <Input
       autoFocus
       type="url"
       aria-label="Ссылка на товар"
       aria-busy={saving}
       aria-invalid={!!error}
       className="pr-10"
       placeholder="https://example.com/product"
       value={draft}
       disabled={saving}
       onChange={event => {setDraft(event.target.value); if(error)setError(null);}}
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
      {saving && <span role="status" aria-label="Сохранение ссылки на товар"
       className="pointer-events-none absolute inset-y-0 right-3 flex items-center">
       <Loader2 aria-hidden="true" className="size-4 animate-spin text-muted-foreground"/>
      </span>}
     </div>
     {error && <p role="alert" className="text-xs text-destructive">{error}</p>}
     {!saving && <div className="flex flex-wrap items-center gap-2">
      <Button type="button" size="sm" disabled={disabled}
       onClick={() => {void save();}}>
       Сохранить
      </Button>
      <Button type="button" size="sm" variant="outline" onClick={cancel}>
       Отмена
      </Button>
     </div>}
    </div>
   )}
  </div>
 );
}
