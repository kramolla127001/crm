import type { ReactNode } from "react";
import { AlertTriangle, Clock, Inbox, Loader2, RefreshCw } from "lucide-react";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { cn } from "@/lib/utils";
import { PRIORITY_LABELS, PRIORITY_TONES, STATUS_LABELS, STATUS_TONES } from "@/lib/labels";
import { isReworkMode, unifiedReviewStatus } from "@/lib/unified-review";
import { workflowStageLabel,workflowStageForTask,mainStatusForTask,workflowColumn } from "@/lib/workflow-columns";
import { taskStatusTagHeading } from "@/lib/task-status-menu-groups";
import { fmtDateTime, fmtRelative, initials, isOverdue, personName } from "@/lib/format";
import type { Priority, Profile, Task, TaskStatus } from "@/lib/types";

/** Dark inset remains on the task table badge, not the modal's stage header. */
function CurrentStatusZone({ children }: { children: ReactNode }) {
  return <div data-current-task-status
    className="inline-flex shrink-0 items-center rounded-[10px] border border-border/60 bg-muted/70 px-[10px] py-[8px] dark:border-border-subtle dark:bg-muted">
    {children}
  </div>;
}

export function StatusBadge({ status, className }: { status: TaskStatus; className?: string }) {
  return <Badge variant={STATUS_TONES[status]} className={className}>
    {STATUS_LABELS[status]}
  </Badge>;
}

/** Subtle vertical separator used between review phase and rework state. */
export function ReviewTagDivider() {
  return <span aria-hidden="true" data-review-tag-divider className="mx-3.5 h-[23px] w-px shrink-0 bg-muted-foreground/45" />;
}

export function ReworkTag({ current = false, underline = false }: { current?: boolean; underline?: boolean }) {
  const badge = <span role="status" aria-label="На доработке"
    className="rounded-md border border-tone-danger/35 bg-tone-danger/10 px-2 py-0.5 text-[11px] font-semibold text-tone-danger">
    На доработке
  </span>;
  // In the active stage modal, show only a straight underline beneath the
  // badge. The darker inset is retained for the table's current rework state.
  if (current && underline) {
    return <span data-current-task-status
      className="relative inline-flex shrink-0 items-center after:pointer-events-none after:absolute after:-bottom-[5px] after:-left-[3px] after:-right-[3px] after:h-px after:bg-tone-danger">
      {badge}
    </span>;
  }
  return current ? <CurrentStatusZone>{badge}</CurrentStatusZone> : badge;
}

/** The table shows a unified review stage and the distinct rework state. */
export function ReviewStatusBadges({ status }: { status: TaskStatus }) {
  return <div className="inline-flex shrink-0 items-center whitespace-nowrap">
    <StatusBadge status={unifiedReviewStatus(status)} />
    {isReworkMode(status) && <><ReviewTagDivider /><ReworkTag current /></>}
  </div>;
}

/** The public status badge represents one exact non-summary Kanban column.
 * Fine-grained review/rework state remains visible as a separate tag. */
export function WorkflowStageBadges({ task }: { task: Task }) {
  const main=mainStatusForTask(task);
  const stage=workflowColumn(workflowStageForTask(task));
  const sub=task.status==="review"||task.status==="design_review"?"На проверке"
    :isReworkMode(task.status)?"На доработке"
    :stage.group==="Общее"?"":stage.title;
  return <div className="inline-flex min-w-0 max-w-full items-center gap-2">
    <Badge variant={STATUS_TONES[task.status]} className="max-w-[13rem] whitespace-normal break-words">
      {taskStatusTagHeading(main)}
    </Badge>
    {sub&&<span className="shrink-0 text-[11px] text-muted-foreground">{sub}</span>}
  </div>;
}

/** Keep the same 16px priority symbols but use theme-aware LD LATTE status colors. */
const PRIORITY_COLOR: Record<Priority,string> = {
  Low: "text-tone-success",
  Medium: "text-tone-warn",
  High: "text-tone-danger",
};

export function PriorityIcon({
  priority, className, decorative = false,
}: { priority: Priority; className?: string; decorative?: boolean }) {
  return <svg
    viewBox="0 0 16 16"
    role={decorative ? undefined : "img"}
    aria-label={decorative ? undefined : `Приоритет: ${PRIORITY_LABELS[priority]}`}
    aria-hidden={decorative || undefined}
    focusable="false"
    className={cn("size-4 shrink-0", PRIORITY_COLOR[priority], className)}
  >
    {priority === "Low" && <path
      d="M12.5 6.1c.5-.3 1.1-.1 1.4.4.3.5.1 1.1-.3 1.3l-5 3c-.3.2-.7.2-1 0l-5-3c-.6-.2-.7-.9-.4-1.3.2-.5.9-.7 1.3-.4L8 8.8l4.5-2.7z"
      fill="currentColor"
    />}
    {priority === "Medium" && <path
      d="M3,4h10c0.6,0,1,0.4,1,1s-0.4,1-1,1H3C2.4,6,2,5.6,2,5S2.4,4,3,4z M3,10h10c0.6,0,1,0.4,1,1s-0.4,1-1,1H3c-0.6,0-1-0.4-1-1S2.4,10,3,10z"
      fill="currentColor"
    />}
    {priority === "High" && <path
      d="M3.5 9.9c-.5.3-1.1.1-1.4-.3s-.1-1.1.4-1.4l5-3c.3-.2.7-.2 1 0l5 3c.5.3.6.9.3 1.4-.3.5-.9.6-1.4.3L8 7.2 3.5 9.9z"
      fill="currentColor"
    />}
  </svg>;
}

export function PriorityBadge({ priority }: { priority: Priority }) {
  return <Badge variant={PRIORITY_TONES[priority]} className="inline-flex items-center gap-1">
    <PriorityIcon priority={priority} decorative />
    {PRIORITY_LABELS[priority]}
  </Badge>;
}

// Retain old exported names for existing Kanban/table consumers.
export const PriorityFlame = PriorityIcon;
export const PriorityDot = PriorityIcon;

export function DeadlineLabel({
  task,
  compact,
  hideIcon = false,
}: {
  task: Pick<Task, "status" | "deadline_at">;
  compact?: boolean;
  /** Hide the inline clock/alert icon inside the editable date field only. */
  hideIcon?: boolean;
}) {
  if (!task.deadline_at) return <span className="text-muted-foreground">без дедлайна</span>;
  const overdue = isOverdue(task);
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 tabular",
        overdue ? "font-medium text-tone-danger" : "text-muted-foreground",
      )}
      title={fmtDateTime(task.deadline_at)}
    >
      {!hideIcon && (overdue ? <AlertTriangle className="size-3.5" /> : <Clock className="size-3.5" />)}
      {compact ? fmtRelative(task.deadline_at) : fmtDateTime(task.deadline_at)}
      {overdue && !compact && " · просрочено"}
    </span>
  );
}

export function Avatar({ person, className }: { person?: Profile | null | undefined; className?: string }) {
  return (
    <span
      title={personName(person)}
      className={cn(
        "inline-flex size-6 shrink-0 items-center justify-center rounded-full border border-background bg-accent text-[10px] font-semibold text-accent-foreground",
        className,
      )}
    >
      {initials(person)}
    </span>
  );
}

export function PersonChip({ person }: { person?: Profile | null | undefined }) {
  if (!person) return <span className="text-muted-foreground">—</span>;
  return (
    <span className="inline-flex min-w-0 items-center gap-2">
      <Avatar person={person} />
      <span className="truncate">{personName(person)}</span>
    </span>
  );
}

export function LoadingState({ label = "Загрузка…" }: { label?: string }) {
  return (
    <div className="flex min-h-40 items-center justify-center gap-2 text-sm text-muted-foreground">
      <Loader2 className="size-4 animate-spin" /> {label}
    </div>
  );
}

export function EmptyState({
  title,
  description,
  action,
  icon,
}: {
  title: string;
  description?: string;
  action?: ReactNode;
  icon?: ReactNode;
}) {
  return (
    <div className="flex min-h-40 flex-col items-center justify-center gap-2 rounded-lg border border-dashed p-8 text-center">
      <div className="text-muted-foreground">{icon ?? <Inbox className="size-6" />}</div>
      <p className="font-medium">{title}</p>
      {description && <p className="max-w-md text-sm text-muted-foreground">{description}</p>}
      {action && <div className="mt-2">{action}</div>}
    </div>
  );
}

export function ErrorState({ error, onRetry }: { error: unknown; onRetry?: () => void }) {
  const msg = error instanceof Error ? error.message : String(error ?? "Ошибка");
  return (
    <div className="flex min-h-40 flex-col items-center justify-center gap-3 rounded-lg border border-tone-danger/30 bg-tone-danger/5 p-6 text-center">
      <AlertTriangle className="size-6 text-tone-danger" />
      <p className="text-sm">{msg}</p>
      {onRetry && (
        <Button size="sm" variant="outline" onClick={onRetry}>
          <RefreshCw /> Повторить
        </Button>
      )}
    </div>
  );
}

export function PageHeader({
  title,
  description,
  actions,
}: {
  title: ReactNode;
  description?: ReactNode;
  actions?: ReactNode;
}) {
  return (
    <div className="flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
      <div className="min-w-0">
        <h1 className="text-xl font-semibold tracking-tight">{title}</h1>
        {description && <p className="mt-1 text-sm text-muted-foreground">{description}</p>}
      </div>
      {actions && <div className="flex flex-wrap items-center gap-2">{actions}</div>}
    </div>
  );
}