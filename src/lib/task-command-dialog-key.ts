import type {TaskAction,TaskStatus} from "@/lib/types";

/**
 * A command dialog must not remount while an in-flight rejection mutates
 * the current review cycle or stylist verification state.
 */
export function taskCommandDialogKey(
 taskId:string,
 action:TaskAction|null,
 reviewerRole:"stylist"|"manager"|null,
 statusOverrideTarget:TaskStatus|null,
):string {
 return [taskId,action??"none",reviewerRole??"unspecified",statusOverrideTarget??""].join(":");
}
