import { LocalApiError } from "./local-client";

/** Only the known active-article uniqueness index is mapped to this error. */
export function isActiveArticleDuplicate(error: unknown): boolean {
  return error instanceof LocalApiError && (
    (error.status === 409 && error.code === "TASK_ACTIVE_ARTICLE_DUPLICATE") ||
    (error.status === 409 && error.code === "23505" &&
      error.message.includes("tasks_active_article_category"))
  );
}

/** PostgreSQL rejects re-entering the same image, cycle and review stage.
 * Explain the workflow action without leaking database constraint names.
 * The legacy 23505 form remains recognized while an older Edge build is cached.
 */
export const REWORK_DUPLICATE_EXPLANATION =
  "Одна или несколько выбранных фотографий уже отправлялись на доработку в текущем цикле проверки. " +
  "Повторно отклонить их в этом же цикле нельзя. Загрузите исправленные версии и отправьте заявку " +
  "на новую проверку. Если это уже новая проверка, обновите заявку и проверьте её статус.";

export function isDuplicateReworkRejection(error: unknown): boolean {
  if (!(error instanceof LocalApiError) || error.status !== 409) return false;
  if (error.code === "REWORK_REJECTION_ALREADY_RECORDED") return true;
  return error.code === "23505" &&
    error.message.includes("review_rejections_slot_id_cycle_stage_key");
}

/** Normalize this one known database failure at the action boundary.
 * Other conflicts, missing permissions and network failures stay unchanged.
 */
export function readableTaskActionError(error: unknown): Error {
  if (isDuplicateReworkRejection(error))
    return new LocalApiError(REWORK_DUPLICATE_EXPLANATION,409,"REWORK_REJECTION_ALREADY_RECORDED");
  return error instanceof Error ? error : new Error("Не удалось выполнить действие");
}

/** Keep notifications for the active task identifiable across modal and popover forms. */
export function taskErrorMessage(taskNumber: number | undefined, message: string): string {
  if (!taskNumber || message.startsWith(`Заявка №${taskNumber}:`)) return message;
  return `Заявка №${taskNumber}: ${message}`;
}

/** Resolve the conflicting request only from rows that this CRM user is allowed to view.
 * PostgreSQL enforces uniqueness using lower(btrim(article)) within a category,
 * excluding completed and cancelled tasks.
 */
export function findActiveArticleConflict<T extends {
 id: string; number: number; category_id: string; ld_article: string | null; status: string;
}>(tasks: readonly T[], categoryId: string, article: string): T | null {
 const normalized = article.trim().toLowerCase();
 if(!normalized || !categoryId) return null;
 return tasks.find(task =>
  task.category_id === categoryId &&
  (task.ld_article ?? "").trim().toLowerCase() === normalized &&
  task.status !== "completed" && task.status !== "cancelled"
 ) ?? null;
}
