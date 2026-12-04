import type { Field } from "@/components/tasks/detail/command-dialog";
import type { Task } from "@/lib/types";

/** Only a stylist confirmation of THIS AI review cycle counts as verification. */
export function stylistVerifiedCurrentCycle(
 task: Pick<Task, "current_cycle" | "stylist_reviewed_cycle">,
): boolean {
 return task.stylist_reviewed_cycle != null && task.stylist_reviewed_cycle === task.current_cycle;
}

/** A reviewer must explain why they proceed without stylist confirmation. */
export function needsStylistBypassReason(
 task: Pick<Task, "status" | "current_cycle" | "stylist_reviewed_cycle">,
): boolean {
 return task.status === "review" && !stylistVerifiedCurrentCycle(task);
}

/** Status overrides to Ready/Rework also require an explanation if no check exists. */
export function needsStylistBypassForStatusChange(
 task: Pick<Task, "status" | "current_cycle" | "stylist_reviewed_cycle">,
 target: string,
): boolean {
 return !stylistVerifiedCurrentCycle(task) &&
  (task.status === "review" || target === "ready" || target === "rework");
}

export function stylistBypassField(): Field {
 return {
  name: "bypass_reason",
  label: "Причина отсутствия проверки стилистом",
  type: "textarea",
  required: true,
  placeholder: "Укажите, почему стилист не подтвердил проверку всех изображений",
 };
}

/** Manager approval requires no user input; authorization and image validation
 * happen in the same server transaction as the transition to Ready.
 * A bypass reason remains mandatory only for manual status overrides.
 */
export function aiApprovalFields(
 _task: Pick<Task, "status" | "current_cycle" | "stylist_reviewed_cycle">,
): Field[] {
 return [];
}

/**
 * Returning selected creator images for rework requires only the rework reason.
 * Stylist bypass is still required for approval or manual status overrides.
 */
export function aiRejectionFields(
 _task?: Pick<Task, "status" | "current_cycle" | "stylist_reviewed_cycle">,
): Field[] {
 return [
  {name:"reason",label:"Причина доработки",type:"textarea",required:true,
   placeholder:"Опишите, какие изменения нужны в выбранных изображениях"},
 ];
}

export function aiRejectionPayload(slotIds:string[],reason:string) {
 return {slot_ids:slotIds,reason:reason.trim()};
}

/** Final manager approval is always one-click in the AI review stage.
 * A stylist review stays independently recorded when one exists.
 */
export function shouldApproveAiDirectly(
 task: Pick<Task, "status" | "current_cycle" | "stylist_reviewed_cycle">,
): boolean {
 return task.status === "review";
}
