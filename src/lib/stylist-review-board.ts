import {applyFilters,type TaskFilters} from "./filters";
import {sharedStylistReviewVisible} from "./task-read-access";
import type {Task,Profile} from "./types";
import type {WorkflowColumnId} from "./workflow-columns";

/** Only the stylist's review column ignores the "Мои" scope. All records
 * must already have passed the server and cache read-authorization checks.
 * Search, quick tags, table view, status filters and other columns keep
 * their existing behavior.
 */
export function stylistSharedReviewBoardTasks(
 permitted:readonly Task[],filtered:readonly Task[],viewer:Profile,
 columns:readonly WorkflowColumnId[],filters:TaskFilters,
):Task[] {
 if(viewer.role!=="stylist"||!viewer.active||!columns.includes("creator.review")||
    filters.scope!=="mine"||filters.quick)return [...filtered];
 const extras=applyFilters([...permitted],{...filters,scope:"all"},viewer.id)
  .filter(task=>sharedStylistReviewVisible(task,viewer,columns));
 if(!extras.length)return [...filtered];
 const included=new Set(filtered.map(task=>task.id));
 for(const task of extras)included.add(task.id);
 // Preserve the original task order while avoiding duplicates.
 return permitted.filter(task=>included.has(task.id));
}
