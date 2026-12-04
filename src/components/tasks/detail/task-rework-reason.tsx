import { AlertCircle, Clock3 } from "lucide-react";
import { PersonChip } from "@/components/common";
import { fmtDateTime } from "@/lib/format";
import type { Profile } from "@/lib/types";

/** Current-cycle reviewer feedback after the photo galleries, before stage comments. */
export function TaskReworkReason({
 reason, author, createdAt,
}: {
 reason: string;
 author?: Profile | undefined;
 createdAt: string;
}) {
 return <section aria-label="Причина доработки"
  className="mt-5 space-y-2 rounded-lg border border-border/80 bg-muted/20 px-4 py-3">
  <h3 className="flex items-center gap-2 text-sm font-semibold text-foreground">
   <AlertCircle className="size-4 shrink-0 text-tone-warn" aria-hidden="true"/>
   Причина доработки
  </h3>
  <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-foreground">{reason}</p>
  <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground">
   <span className="inline-flex items-center gap-1.5">
    Проверяющий: {author?<PersonChip person={author}/>: "Сотрудник не указан"}
   </span>
   <time className="inline-flex items-center gap-1" dateTime={createdAt}>
    <Clock3 className="size-3" aria-hidden="true"/>
    {fmtDateTime(createdAt)}
   </time>
  </div>
 </section>;
}
