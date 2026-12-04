import type { ReactNode } from "react";
import { Pencil } from "lucide-react";

/** Field-level actions are shown only when the current user may perform them. */
export function DetailRow({
  title, children, onEdit,
}: {
  title: string;
  children: ReactNode;
  onEdit?: (() => void) | undefined;
}) {
  return (
    <div className="min-w-0">
      <dt className="flex min-w-0 items-center gap-1.5 text-xs text-muted-foreground">
        <span>{title}</span>
        {onEdit && (
          <button
            type="button"
            aria-label={`Редактировать поле «${title}»`}
            title={`Редактировать: ${title}`}
            onClick={onEdit}
            className="inline-flex size-6 shrink-0 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
          >
            <Pencil className="size-3.5" aria-hidden="true" />
          </button>
        )}
      </dt>
      <dd className="mt-1 break-words text-sm">{children || "—"}</dd>
    </div>
  );
}
