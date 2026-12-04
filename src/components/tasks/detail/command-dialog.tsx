import { useEffect, useId, useState, type FormEvent, type ReactNode } from "react";
import { Loader2 } from "lucide-react";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { RequiredMark } from "@/components/ui/required-mark";
import { Textarea } from "@/components/ui/textarea";
import { Switch } from "@/components/ui/switch";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { toast } from "@/lib/toast";
import { taskErrorMessage } from "@/lib/task-errors";

export type FieldValue = string | boolean;
export type Values = Record<string, FieldValue>;

export interface Field {
  name: string;
  label: string;
  type: "text" | "textarea" | "number" | "url" | "select" | "switch" | "datetime";
  required?: boolean;
  options?: { value: string; label: string }[];
  min?: number;
  max?: number;
  step?: number;
  placeholder?: string;
  hint?: string;
  defaultValue?: FieldValue;
  showIf?: (v: Values) => boolean;
}

export const NONE = "__none";

type CommandFormProps = {
  fields?: Field[];
  submitLabel?: string;
  destructive?: boolean | undefined;
  onSubmit: (values: Values) => Promise<unknown>;
  onCancel: () => void;
  onBusyChange?: (busy: boolean) => void;
  focusField?: string | undefined;
  children?: ReactNode;
  taskNumber?: number | undefined;
};

/**
 * Shared validated action form: rendered in a centered dialog for workflow
 * commands and in the task's in-place right panel for editable fields.
 */
export function CommandForm({
  fields = [],
  submitLabel = "Подтвердить",
  destructive,
  onSubmit,
  onCancel,
  onBusyChange,
  focusField,
  children,
  taskNumber,
}: CommandFormProps) {
  const idPrefix = useId();
  const [values, setValues] = useState<Values>(() =>
    Object.fromEntries(fields.map(f => [
      f.name,
      f.defaultValue ?? (f.type === "switch" ? false : f.type === "select" ? NONE : ""),
    ])) as Values,
  );
  const [busy, setBusy] = useState(false);

  useEffect(() => { onBusyChange?.(busy); }, [busy, onBusyChange]);

  const visible = fields.filter(f => !f.showIf || f.showIf(values));
  const set = (name: string, value: FieldValue) => setValues(previous => ({...previous, [name]: value}));

  const notifyError = (message: string) => toast.error(taskErrorMessage(taskNumber, message));

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    for (const f of visible) {
      const value = values[f.name];
      if (f.required && (value === NONE || value === undefined ||
        (typeof value === "string" && !value.trim()))) {
        notifyError(`Заполните поле «${f.label}»`);
        return;
      }
      if (f.type === "number" && value !== "") {
        const number = Number(value);
        if (Number.isNaN(number)) { notifyError(`«${f.label}» — должно быть число`); return; }
        if (f.min !== undefined && number < f.min) { notifyError(`«${f.label}» — не меньше ${f.min}`); return; }
        if (f.max !== undefined && number > f.max) { notifyError(`«${f.label}» — не больше ${f.max}`); return; }
      }
      if (f.type === "url" && typeof value === "string" && value && !/^https?:\/\//i.test(value)) {
        notifyError(`«${f.label}» — ссылка должна начинаться с http(s)://`);
        return;
      }
    }
    setBusy(true);
    try {
      await onSubmit(values);
    } catch (err) {
      notifyError(err instanceof Error ? err.message : "Ошибка");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={submit} className="flex min-h-0 flex-1 flex-col gap-4">
      <div className="space-y-4">
        {children}
        {visible.map(f => {
          const id = `${idPrefix}-${f.name}`;
          return (
            <div key={f.name} className="space-y-1.5">
              {f.type === "switch" ? (
                <div className="flex items-center gap-3">
                  <Switch id={id} checked={!!values[f.name]} onCheckedChange={v => set(f.name, v)} />
                  <Label htmlFor={id}>{f.label}</Label>
                </div>
              ) : (
                <>
                  <Label htmlFor={id}>{f.label}{f.required && <RequiredMark/>}</Label>
                  {f.type === "textarea" ? (
                    <Textarea id={id} autoFocus={f.name === focusField} rows={3}
                      placeholder={f.placeholder} value={String(values[f.name] ?? "")}
                      onChange={e => set(f.name, e.target.value)} />
                  ) : f.type === "select" ? (
                    <Select value={String(values[f.name] ?? NONE)} onValueChange={v => set(f.name, v)}>
                      <SelectTrigger id={id} autoFocus={f.name === focusField}>
                        <SelectValue placeholder={f.placeholder ?? "Не выбрано"} />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value={NONE}>{f.placeholder ?? "Не выбрано"}</SelectItem>
                        {f.options?.map(o => <SelectItem key={o.value} value={o.value}>{o.label}</SelectItem>)}
                      </SelectContent>
                    </Select>
                  ) : (
                    <Input id={id} autoFocus={f.name === focusField}
                      type={f.type === "datetime" ? "datetime-local" : f.type}
                      min={f.min} max={f.max} step={f.step} placeholder={f.placeholder}
                      value={String(values[f.name] ?? "")} onChange={e => set(f.name, e.target.value)} />
                  )}
                </>
              )}
              {f.hint && <p className="text-xs text-muted-foreground">{f.hint}</p>}
            </div>
          );
        })}
      </div>
      <div className="mt-auto flex flex-wrap justify-end gap-2 border-t pt-4">
        <Button type="button" variant="outline" disabled={busy} onClick={onCancel}>Отмена</Button>
        <Button type="submit" variant={destructive ? "destructive" : "default"} disabled={busy}>
          {busy && <Loader2 className="size-4 animate-spin" aria-hidden="true" />}
          {submitLabel}
        </Button>
      </div>
    </form>
  );
}

export function CommandDialog({
  open, onOpenChange, title, description, fields = [],
  submitLabel = "Подтвердить", destructive, onSubmit, children, taskNumber,
}: {
  open: boolean;
  onOpenChange: (value: boolean) => void;
  title: string;
  description?: ReactNode;
  fields?: Field[];
  submitLabel?: string;
  destructive?: boolean;
  onSubmit: (values: Values) => Promise<unknown>;
  children?: ReactNode;
  taskNumber?: number | undefined;
}) {
  const [busy, setBusy] = useState(false);
  return (
    <Dialog open={open} onOpenChange={next => {if (!busy) onOpenChange(next);}}>
      <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-lg">
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          {description && <DialogDescription asChild><div>{description}</div></DialogDescription>}
        </DialogHeader>
        <CommandForm
          taskNumber={taskNumber}
          fields={fields}
          submitLabel={submitLabel}
          destructive={destructive}
          onBusyChange={setBusy}
          onCancel={() => onOpenChange(false)}
          onSubmit={async values => {
            await onSubmit(values);
            onOpenChange(false);
          }}
        >{children}</CommandForm>
      </DialogContent>
    </Dialog>
  );
}

export const val = {
  str: (v: FieldValue | undefined) => (typeof v === "string" && v !== NONE ? v.trim() : ""),
  opt: (v: FieldValue | undefined) => {
    const s = typeof v === "string" && v !== NONE ? v.trim() : "";
    return s || undefined;
  },
  num: (v: FieldValue | undefined) => (v === "" || v === undefined ? undefined : Number(v)),
  iso: (v: FieldValue | undefined) => (typeof v === "string" && v ? new Date(v).toISOString() : undefined),
};
