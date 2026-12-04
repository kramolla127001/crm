import type { TaskStatus } from "./types";

/** Explicit manual selector order; the two rework states are reachable only
 * by rejecting selected photos during AI/design review, not by overriding a
 * status. Do not change TASK_STATUSES or Kanban column ordering.
 */
export const MANUAL_STATUS_OPTIONS = [
  "to_do",
  "stylist",
  "in_progress",
  "review",
  "ready",
  "testing",
  "design",
  "design_review",
  "completed",
  "cancelled",
] as const satisfies readonly TaskStatus[];
