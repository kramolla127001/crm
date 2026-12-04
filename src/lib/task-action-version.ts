import type {TaskAction} from "./types";

/** Must stay aligned with the expected_version guard in public.task_transition.
 * A missing version is a conflict, not an optional optimistic-lock bypass.
 */
const VERSIONED_ACTIONS: ReadonlySet<TaskAction> = new Set<TaskAction>([
  "update",
  "deadline",
  "change_status",
  "edit_dates",
  "update_testing_notes",
  "route_styling",
]);

export function requiresTaskVersion(action:TaskAction):boolean {
  return VERSIONED_ACTIONS.has(action);
}
