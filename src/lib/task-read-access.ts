import type {Profile,Task} from "./types";
import {liveColumnsForTask,type WorkflowColumnId} from "./workflow-columns";

/** The stylist's creator.review column also shows all its tasks while "Мои"
 * is enabled, preserving the established shared-review exception. This is a
 * presentation filter, not a separate access grant.
 */
export function sharedStylistReviewVisible(
 task:Task,viewer:Profile,accessibleColumns:readonly WorkflowColumnId[],
):boolean {
 return viewer.active && viewer.role==="stylist" &&
  accessibleColumns.includes("creator.review") &&
  liveColumnsForTask(task).includes("creator.review");
}

/** Defensive browser-cache guard mirroring PostgreSQL private.can_view_task.
 * A role sees EVERY current request in ANY of its configured live or manager
 * aggregate columns, with no assignment/ownership condition. A legacy
 * tasks.view_own or tasks.view_all grant never bypasses role columns.
 * The "Мои" switch remains an optional filter, not a visibility rule.
 * Server authorization remains authoritative for all data and actions.
 */
export function filterTasksByReadPermissions(
 tasks:readonly Task[],viewer:Profile,
 accessibleColumns:readonly WorkflowColumnId[]=[],
):Task[] {
 if(!viewer.active)return [];
 if(viewer.role==="superuser")return [...tasks];
 if(accessibleColumns.length===0)return [];
 const columns=new Set<WorkflowColumnId>(accessibleColumns);
 return tasks.filter(task=>liveColumnsForTask(task).some(column=>columns.has(column)));
}
