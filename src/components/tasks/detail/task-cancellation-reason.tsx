import { Ban, Clock3 } from "lucide-react";
import { PersonChip } from "@/components/common";
import { fmtDateTime } from "@/lib/format";
import type { Profile } from "@/lib/types";

/** Cancellation feedback is shown inside the Cancelled stage, not in its empty comment list. */
export function TaskCancellationReason({
 reason, author, createdAt,
}: {
 reason: string;
 author?: Profile | undefined;
 createdAt: string;
}) {
 return <section aria-label="Причина отмены"
  className="space-y-2 rounded-lg border border-destructive/25 bg-destructive/5 px-4 py-3">
  <h3 className="flex items-center gap-2 text-sm font-semibold text-foreground">
   <Ban className="size-4 shrink-0 text-destructive" aria-hidden="true"/>
   Причина отмены
  </h3>
  <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-foreground">{reason}</p>
  <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground">
   <span className="inline-flex items-center gap-1.5">
    Отменил: {author?<PersonChip person={author}/>:"Сотрудник не указан"}
   </span>
   <time className="inline-flex items-center gap-1" dateTime={createdAt}>
    <Clock3 className="size-3" aria-hidden="true"/>
    {fmtDateTime(createdAt)}
   </time>
  </div>
 </section>;
}
