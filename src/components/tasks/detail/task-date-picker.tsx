import { useId, useState, type ReactNode } from "react";
import { format, isValid } from "date-fns";
import { ru } from "date-fns/locale";
import { CalendarDays, Loader2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Calendar } from "@/components/ui/calendar";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover";
import { Textarea } from "@/components/ui/textarea";
import { toDatetimeLocal } from "@/lib/format";
import { toast } from "@/lib/toast";
import { taskErrorMessage } from "@/lib/task-errors";

export type EditableTaskDate = "started_at" | "deadline_at" | "completed_at";

export function TaskDatePicker({
  label, value, editable, saving = false, requireReason = false, children, onSave, taskNumber,
}: {
  label: string;
  value: string | null | undefined;
  editable: boolean;
  saving?: boolean;
  requireReason?: boolean;
  children: ReactNode;
  onSave: (isoValue: string | null, reason: string) => Promise<void>;
  taskNumber?: number;
}) {
  const notifyError = (message: string) => toast.error(taskErrorMessage(taskNumber, message));
  const timeId = useId();
  const reasonId = useId();
  const [open, setOpen] = useState(false);
  const [day, setDay] = useState<Date | undefined>(() => value ? new Date(value) : undefined);
  const [time, setTime] = useState(() => toDatetimeLocal(value).slice(11, 16) || "12:00");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);

  const onOpenChange = (next: boolean) => {
    if (busy) return;
    if (next) {
      const initial = value ? new Date(value) : null;
      setDay(initial && isValid(initial) ? initial : undefined);
      setTime(toDatetimeLocal(value).slice(11, 16) || "12:00");
      setReason("");
      
    }
    setOpen(next);
  };

  if (!editable) return <span className="block min-w-0 break-words">{children}</span>;

  const submit = async (cleared = false) => {
    if (busy || saving) return;
    if (!cleared && !day) {
      notifyError("Выберите дату в календаре");
      return;
    }
    if (cleared && requireReason) return;
    if (!cleared && !/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(time)) {
      notifyError("Укажите корректное время");
      return;
    }
    if (requireReason && !reason.trim()) {
      notifyError("Укажите причину изменения срока");
      return;
    }
    const [hours, minutes] = time.split(":").map(Number);
    const nextDate = !cleared && day
      ? new Date(day.getFullYear(), day.getMonth(), day.getDate(), hours, minutes)
      : null;
    if (nextDate && !isValid(nextDate)) {
      notifyError("Некорректная дата");
      return;
    }
    const nextValue = nextDate?.toISOString() ?? null;
    if ((nextValue === null && !value) ||
      (nextDate && value && toDatetimeLocal(value) === format(nextDate, "yyyy-MM-dd'T'HH:mm"))) {
      setOpen(false);
      return;
    }
    setBusy(true);
    
    try {
      await onSave(nextValue, reason.trim());
      setOpen(false);
    } catch (err) {
      notifyError(err instanceof Error ? err.message : "Не удалось сохранить дату");
    } finally {
      setBusy(false);
    }
  };

  return (
    <Popover open={open} onOpenChange={onOpenChange}>
      <PopoverTrigger asChild>
        <button
          type="button"
          disabled={saving}
          aria-label={`Открыть календарь: ${label}`}
          className="flex min-h-9 w-full min-w-0 items-center justify-between gap-1.5 rounded-md border border-input bg-transparent px-2 py-1.5 text-left text-sm text-foreground transition-colors hover:border-primary/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:cursor-wait disabled:opacity-60"
        >
          <span className="min-w-0 flex-1 break-words">{children}</span>
          <CalendarDays className="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
        </button>
      </PopoverTrigger>
      <PopoverContent
        align="end"
        side="left"
        sideOffset={8}
        className="w-auto max-w-[calc(100vw-1rem)] p-3"
        aria-label={`Календарь: ${label}`}
      >
        <div className="space-y-3">
          <p className="text-sm font-semibold text-foreground">{label}</p>
          <Calendar
            mode="single"
            locale={ru}
            selected={day}
            defaultMonth={day ?? new Date()}
            onSelect={setDay}
            className="p-0"
            disabled={busy}
          />
          <div className="space-y-1.5">
            <Label htmlFor={timeId}>Время</Label>
            <Input
              id={timeId}
              type="time"
              step={60}
              value={time}
              disabled={busy}
              onChange={event => setTime(event.target.value)}
            />
          </div>
          {requireReason && (
            <div className="space-y-1.5">
              <Label htmlFor={reasonId}>Причина изменения срока</Label>
              <Textarea
                id={reasonId}
                rows={2}
                required
                value={reason}
                disabled={busy}
                onChange={event => setReason(event.target.value)}
                placeholder="Укажите причину изменения"
              />
            </div>
          )}
          <div className="flex flex-wrap items-center justify-end gap-2 border-t pt-3">
            {!requireReason && value && (
              <Button type="button" size="sm" variant="outline"
                disabled={busy || saving} onClick={() => { void submit(true); }}>
                Очистить
              </Button>
            )}
            <Button type="button" size="sm" variant="outline" disabled={busy}
              onClick={() => onOpenChange(false)}>Отмена</Button>
            <Button type="button" size="sm" disabled={busy || saving || !day}
              onClick={() => { void submit(); }}>
              {busy && <Loader2 className="size-4 animate-spin" aria-hidden="true" />}
              Сохранить
            </Button>
          </div>
        </div>
      </PopoverContent>
    </Popover>
  );
}
