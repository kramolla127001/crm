import { personName } from "./format";
import type { WorkflowColumnId } from "./workflow-columns";
import type { PhaseArchiveSummary } from "./api";
import type { Profile, Task } from "./types";

type ExecutorRole = "stylist" | "creator" | "designer" | "testing" | "manager";
export type KanbanExecutor = { label: string; name: string };

const ROLE_BY_COLUMN: Partial<Record<WorkflowColumnId, ExecutorRole>> = {
  "manager.styling": "stylist",
  "styling.queue": "stylist",
  "styling.active": "stylist",
  "styling.done": "stylist",
  "manager.creator": "creator",
  "creator.active": "creator",
  "creator.review": "creator",
  "creator.done": "creator",
  "manager.design": "designer",
  "design.queue": "designer",
  "design.active": "designer",
  "design.review": "designer",
  "design.done": "designer",
  "manager.testing": "testing",
  "testing.queue": "testing",
  "testing.active": "testing",
  "testing.done": "testing",
};

const LABEL_BY_ROLE: Record<ExecutorRole, string> = {
  stylist: "Стилист",
  creator: "AI-креатор",
  designer: "Дизайнер",
  testing: "Тестировщик",
  manager: "Менеджер",
};

/**
 * Read stable workflow-column IDs, never a presentation group or translated label.
 * Shared "Общее" columns have no departmental phase: intake defaults to
 * the creator, while completed tasks use their actual category route.
 * Finished testing is attributed to the responsible manager, not the tester.
 */
function executorRole(columnId: WorkflowColumnId, task?: Task): ExecutorRole {
  const role = ROLE_BY_COLUMN[columnId];
  if (role) return role;
  if (task?.status === "completed") {
    return task.category?.route === "design" ? "designer" : "manager";
  }
  return "creator";
}

function displayName(
  id: string | null | undefined,
  profile: Profile | null | undefined,
  profileNames: ReadonlyMap<string, string>,
): string {
  if (!id) return "Не назначен";
  return profileNames.get(id) ??
    (profile?.id === id ? personName(profile) : "Сотрудник");
}

/** An in-progress testing phase belongs to its responsible manager. */
export function taskKanbanExecutor(
  columnId: WorkflowColumnId,
  task: Task,
  profileNames: ReadonlyMap<string, string>,
): KanbanExecutor {
  // A cancellation is an action, not a worker phase. Keep the actual actor
  // even if a different stylist/creator/designer was last assigned.
  if (task.status === "cancelled") {
    const actorId = task.cancelled_by;
    const actor = task.cancelled_by_profile ??
      [task.manager, task.secondary_manager, task.initiator, task.stylist,
       task.creator, task.designer].find(profile => profile?.id === actorId) ?? null;
    return {
      label: "Отменил",
      name: actorId ? displayName(actorId, actor, profileNames) : "Неизвестно",
    };
  }
  const role = executorRole(columnId, task);
  const id = role === "stylist" ? task.stylist_id
    : role === "creator" ? task.creator_id
    : role === "designer" ? task.designer_id
    : (task.manager_id ?? task.created_by);
  const profile = role === "stylist" ? task.stylist
    : role === "creator" ? task.creator
    : role === "designer" ? task.designer
    : task.manager?.id === id ? task.manager : task.initiator;
  return { label: LABEL_BY_ROLE[role], name: displayName(id, profile, profileNames) };
}

/** A frozen snapshot always uses its own phase assignee, not the live task. */
export function archiveKanbanExecutor(
  columnId: WorkflowColumnId,
  archive: PhaseArchiveSummary,
  profileNames: ReadonlyMap<string, string>,
): KanbanExecutor {
  return {
    label: LABEL_BY_ROLE[executorRole(columnId)],
    name: displayName(archive.assignee_id, null, profileNames),
  };
}
