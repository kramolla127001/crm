import { availableActions } from "./permissions";
import { shouldApproveAiDirectly, needsStylistBypassForStatusChange } from "./ai-review";
import type { Profile, Task, TaskAction, TaskStatus } from "./types";
import { isReworkDestination } from "./rework-selection";

export type KanbanTransition = {
  action: TaskAction;
  /** Server-safe actions can be executed immediately; other actions need the task form. */
  immediate: boolean;
};

/**
 * Plan a permission-aware move from the task Details selector or Kanban drop.
 * The caller executes immediate commands or opens the existing task form
 * when a reason, review selection or testing result is required.
 * PostgreSQL remains the final authorization and workflow authority.
 */
export function planKanbanTransition(
  task: Task,
  target: TaskStatus,
  actor: Profile,
): KanbanTransition | null {
  if (target === task.status) return null;
  const allowed = new Set(availableActions(task, actor));
  // Rework is never an arbitrary status override, even for Superuser.
  // Only a reviewer may reject selected photographs and give a reason,
  // during the respective review stage.
  if (isReworkDestination(target)) {
    if (task.status === "review" && target === "rework" && allowed.has("reject_ai"))
      return { action: "reject_ai", immediate: false };
    if (task.status === "design_review" && target === "design_rework" && allowed.has("reject_design"))
      return { action: "reject_design", immediate: false };
    return null;
  }
  if (task.status === "design_review" && target === "completed" && allowed.has("approve_design"))
    return { action: "approve_design", immediate: true };
  if ((task.status === "design" || task.status === "design_rework") &&
      target === "design_review" && allowed.has("submit_design"))
    return { action: "submit_design", immediate: true };
  if (task.status === "review" && target === "ready" &&
      allowed.has("approve_ai"))
    return { action: "approve_ai", immediate: true };
  if (task.status === "testing" && target === "completed" &&
      allowed.has("finish_test"))
    return { action: "finish_test", immediate: true };
  // A privileged override is a fallback, not a substitute for an available
  // workflow command. Both Status and Kanban must preserve the same audit,
  // completion/snapshot and validation behavior when normal actions exist.
  const manualOverride = (): KanbanTransition | null => allowed.has("change_status") ? {
    action: "change_status",
    immediate: target !== "cancelled" && !needsStylistBypassForStatusChange(task, target),
  } : null;
  if (task.status === "completed" || task.status === "cancelled") return manualOverride();
  let action: TaskAction | null = null;

  if (target === "cancelled") action = "cancel";
  else if (task.status === "to_do" && target === "in_progress")
    action = allowed.has("claim") ? "claim" : null;
  else if ((task.status === "to_do" || task.status === "in_progress") && target === "stylist")
    action = "set_stylist";
  else if (task.status === "stylist" && target === "in_progress")
    action = "finish_stylist";
  else if (["in_progress", "rework"].includes(task.status) && target === "review")
    action = "submit_ai";
  else if (task.status === "review" && target === "rework")
    action = "reject_ai";
  else if (task.status === "review" && target === "ready")
    action = "approve_ai";
  else if (task.status === "ready" && task.category?.route === "design" &&
    target === "design" && (!task.designer_id || task.designer_id === actor.id))
    action = "claim_design";
  else if (task.status === "ready" && target === "testing")
    action = "start_test";
  else if (task.status === "testing" && target === "completed")
    action = "finish_test";
  else if (["design", "design_rework"].includes(task.status) && target === "design_review")
    action = "submit_design";
  else if (task.status === "design_review" && target === "design_rework")
    action = "reject_design";
  else if (task.status === "design_review" && target === "completed")
    action = "approve_design";

  if (!action || !allowed.has(action)) return manualOverride();
  return {
    action,
    immediate: ["claim", "claim_design", "set_stylist", "finish_stylist", "submit_ai", "submit_design", "start_test", "finish_test", "approve_design"].includes(action)
      || (action === "approve_ai" && shouldApproveAiDirectly(task)),
  };
}
