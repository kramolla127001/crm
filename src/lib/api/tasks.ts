import { gateway, currentLocalSession } from "../local-client";
import type { Category, Profile, Task, TaskAction } from "../types";
import { AppError } from "./shared";

/** Exhaust the server's access-checked cursor pages; never silently omit old tasks. */
export async function fetchTasks(): Promise<Task[]> {
  const all: Task[] = [];
  const sessionToken = currentLocalSession()?.token;
  let beforeNumber: string | undefined;
  const pageSize = 250;
  for (;;) {
    // Do not combine authorized pages from different accounts after login/logout.
    if(currentLocalSession()?.token !== sessionToken)
      throw new AppError("Сессия изменилась. Обновите список заявок");
    const batch = await gateway<Task[]>("tasks",
      beforeNumber ? { before_number: beforeNumber } : {});
    if(currentLocalSession()?.token !== sessionToken)
      throw new AppError("Сессия изменилась. Обновите список заявок");
    if (!Array.isArray(batch)) throw new AppError("Не удалось загрузить список заявок");
    all.push(...batch);
    if (batch.length < pageSize) return all;
    const number = batch.at(-1)?.number;
    if (typeof number !== "number" || !Number.isSafeInteger(number) ||
        (beforeNumber !== undefined && number >= Number(beforeNumber))) {
      throw new AppError("Не удалось продолжить загрузку заявок: некорректный курсор");
    }
    beforeNumber = String(number);
  }
}
export async function fetchTask(id: string): Promise<Task | null> {
  return gateway<Task | null>("task", { task_id: id });
}

export function hydrateTask(t: Task, profiles: Map<string, Profile>, categories: Map<string, Category>): Task {
  const findProfile = (id: string | null) => id ? profiles.get(id) ?? null : null;
  return {
    ...t, category: t.category ?? categories.get(t.category_id) ?? null,
    initiator: t.initiator ?? findProfile(t.created_by),
    manager: t.manager ?? findProfile(t.manager_id ?? t.created_by) ?? t.initiator ?? null,
    secondary_manager: t.secondary_manager ?? findProfile(t.secondary_manager_id ?? null),
    creator: t.creator ?? findProfile(t.creator_id),
    stylist: t.stylist ?? findProfile(t.stylist_id),
    designer: t.designer ?? findProfile(t.designer_id),
    cancelled_by_profile: t.cancelled_by_profile ??
      findProfile(t.cancelled_by ?? null),
  };
}

export interface CreateTaskPayload {
 category_id:string; ld_article:string; description:string; priority:string;
}
export async function createTask(payload: CreateTaskPayload): Promise<Task> {
  const result = await gateway<{ task?: Task }>("task_command", { type: "create", payload });
  if (!result?.task) throw new AppError("Сервер не вернул созданную заявку");
  return result.task;
}
/** Commit a pre-uploaded manager-reference draft atomically with task creation.
 * If creation validation fails, the draft and its uploaded photos remain
 * available for correction and retry, without creating an incomplete task.
 */
export async function createTaskWithDraft(payload:CreateTaskPayload,draftId:string):Promise<Task>{
 const result=await gateway<{task?:Task}>("task_draft_commit",{
  draft_id:draftId,payload,
 });
 if(!result?.task)throw new AppError("Сервер не вернул созданную заявку");
 return result.task;
}
/** Manager assignment is permission-checked separately; created_by never changes. */
export async function assignTaskManager(taskId: string, managerId: string, expectedVersion: number) {
  return gateway<{ task?: Task }>("manager_assign", {
    task_id: taskId, manager_id: managerId, expected_version: expectedVersion,
  });
}
/** Permission-gated visual marker, independent from status/workflow actions. */
export async function setTaskFlag(taskId: string, flagged: boolean, reason: string | null, expectedVersion: number) {
  return gateway<{task: Task}>("task_flag_set", {
    task_id: taskId, flagged, reason, expected_version: expectedVersion,
  });
}

export async function runTaskAction(taskId: string, action: TaskAction, payload: Record<string, unknown> = {}) {
  return gateway<{ task?: Task }>("task_command", { type: "action", task_id: taskId, action, payload });
}

/** Second manager assignment is authorized independently from the primary slot. */
export async function assignSecondaryTaskManager(
  taskId: string, managerId: string | null, expectedVersion: number,
) {
  return gateway<{ task?: Task }>("secondary_manager_assign", {
    task_id: taskId, manager_id: managerId, expected_version: expectedVersion,
  });
}

/** Irreversibly deletes a task, its related database records and all Storage objects.
 * The server validates the CRM session and the tasks.delete permission. */
export async function permanentlyDeleteTask(taskId: string): Promise<{ id: string; number: number }> {
  return gateway<{ id: string; number: number }>("task_delete", { task_id: taskId });
}
