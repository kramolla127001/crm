import { useState } from "react";
import { X } from "lucide-react";
import { CommandForm, type Field, type Values } from "@/components/tasks/detail/command-dialog";

export function TaskEditPanel({
  title, fieldLabel, fields, focusField, onClose, onSubmit, taskNumber,
}: {
  title: string;
  fieldLabel: string;
  fields: Field[];
  focusField?: string | undefined;
  onClose: () => void;
  onSubmit: (values: Values) => Promise<unknown>;
  taskNumber?: number;
}) {
  const [busy, setBusy] = useState(false);
  return (
    <div className="flex h-full min-h-0 flex-col">
      <div className="flex shrink-0 items-start gap-3 border-b px-5 py-4">
        <div className="min-w-0 flex-1">
          <span className="text-xs font-medium uppercase tracking-wide text-muted-foreground">Редактирование заявки</span>
          <h2 id="task-edit-panel-title" className="mt-1 text-base font-semibold text-foreground">{title}</h2>
          <p className="mt-1 text-xs text-muted-foreground">
            {fieldLabel === "Стилист" ? "Выбор стилиста может изменить этап заявки." :
              `Выбрано поле «${fieldLabel}». Изменения сохранятся после подтверждения.`}
          </p>
        </div>
        <button
          type="button"
          disabled={busy}
          onClick={onClose}
          title="Закрыть панель редактирования"
          aria-label="Закрыть панель редактирования"
          className="inline-flex size-8 shrink-0 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-50"
        >
          <X className="size-4" aria-hidden="true" />
        </button>
      </div>
      <div className="flex min-h-0 flex-1 flex-col overflow-y-auto px-5 py-5">
        <CommandForm
          taskNumber={taskNumber}
          fields={fields}
          focusField={focusField}
          submitLabel="Сохранить"
          onBusyChange={setBusy}
          onSubmit={onSubmit}
          onCancel={onClose}
        />
      </div>
    </div>
  );
}
