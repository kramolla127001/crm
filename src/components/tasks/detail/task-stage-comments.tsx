import { ChevronDown, MessageSquareText } from "lucide-react";
import { useId, useState } from "react";
import { PersonChip } from "@/components/common";
import { CommentRoleBadge } from "@/components/tasks/detail/comment-role-badge";
import { CommentPhotoComposer, CommentPhotoGrid } from "@/components/tasks/detail/comment-photos";
import { fmtDateTime } from "@/lib/format";
import type { Profile, TaskStageComment } from "@/lib/types";

/** A private discussion for ONE visit to a workflow stage. */
export function TaskStageComments({
  stageId, comments, profiles, roleNames, canWrite, onSubmit, taskNumber, hideWhenEmpty=false,
  allowAttachments=true,
}: {
  stageId: string;
  comments: readonly TaskStageComment[];
  profiles: ReadonlyMap<string, Profile>;
  roleNames?:ReadonlyMap<string,string> | undefined;
  canWrite: boolean;
  /** Queued stages allow text comments, never file attachments. */
  allowAttachments?: boolean;
  onSubmit: (stageId: string, body: string, photos?: File[]) => Promise<void>;
  taskNumber?: number;
  /** Only suppress empty discussions on completed tasks. */
  hideWhenEmpty?: boolean;
}) {
  const [draft, setDraft] = useState("");
  const [collapsedStageId, setCollapsedStageId] = useState<string | null>(null);
  const threadId = useId();
  const scoped = comments.filter(comment => comment.stage_id === stageId)
    .slice().sort((a, b) => a.created_at.localeCompare(b.created_at) || a.id.localeCompare(b.id));

  const canCollapse = scoped.length > 5;
  const collapsed = canCollapse && collapsedStageId === stageId;

  if(hideWhenEmpty && scoped.length===0)return null;

  return <section aria-label="Комментарии этапа" className="border-t border-border/70 px-4 py-3">
    <div className="mb-3 flex flex-wrap items-center justify-between gap-2 text-sm font-semibold text-foreground">
      <div className="flex items-center gap-2">
        <MessageSquareText className="size-4 text-muted-foreground" aria-hidden="true"/>
        <h3>Комментарии этапа</h3>
        <span className="rounded-md bg-muted px-1.5 py-0.5 text-xs font-medium text-muted-foreground">
          {scoped.length}
        </span>
      </div>
      {canCollapse && <button type="button"
        aria-expanded={!collapsed} aria-controls={threadId}
        onClick={() => setCollapsedStageId(current => current === stageId ? null : stageId)}
        className="inline-flex items-center gap-1.5 rounded-md px-2 py-1 text-xs font-medium text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
        {collapsed ? "Развернуть" : "Свернуть"}
        <ChevronDown className={`size-4 transition-transform ${collapsed ? "-rotate-90" : ""}`} aria-hidden="true"/>
      </button>}
    </div>
    {scoped.length
      ? <div id={threadId} className={collapsed ? "hidden" : "mb-3 space-y-3"} aria-label="Обсуждение этапа">
        {!collapsed && scoped.map(comment => <article key={comment.id}
          className="rounded-lg border border-border/70 bg-background/50 p-3">
          <div className="mb-1.5 flex flex-wrap items-center justify-between gap-2 text-xs text-muted-foreground">
            <span className="inline-flex min-w-0 flex-wrap items-center gap-2">
              {comment.author_id && profiles.has(comment.author_id)
                ? <>
                    <PersonChip person={profiles.get(comment.author_id)!}/>
                    <CommentRoleBadge person={profiles.get(comment.author_id)!} roleNames={roleNames}/>
                  </>
                : "Сотрудник не указан"}
            </span>
            <time dateTime={comment.created_at}>{fmtDateTime(comment.created_at)}</time>
          </div>
          {!!comment.body && <p className="whitespace-pre-wrap break-words text-sm text-foreground">{comment.body}</p>}
          <CommentPhotoGrid photos={comment.photos}/>
        </article>)}
      </div>
      : <p className="mb-3 text-xs text-muted-foreground">На этом этапе комментариев пока нет.</p>}
    {canWrite && <CommentPhotoComposer
      label="Новый комментарий этапа"
      placeholder="Написать комментарий к этому этапу…"
      errorPrefix={taskNumber ? `Заявка №${taskNumber}` : ""}
      value={draft} onChange={setDraft} allowAttachments={allowAttachments}
      onSend={async files => {
        if (files.length) await onSubmit(stageId, draft.trim(), files);
        else await onSubmit(stageId, draft.trim());
        setDraft("");
        // After posting, reveal the conversation so the new message is visible.
        setCollapsedStageId(current => current === stageId ? null : current);
      }}
    />}
  </section>;
}
