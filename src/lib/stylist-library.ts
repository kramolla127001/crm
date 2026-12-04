import type {Task,Profile} from "./types";
import {workflowStageForTask} from "./workflow-columns";
import {hasPermission} from "./permissions";

/** The independent library grant never requires self-assignment or regular
 * photo upload permissions. SQL additionally verifies task visibility.
 */
export function canUseStylistLibrary(
 task:Pick<Task,"status"|"workflow_stage_id"|"stylist_id"|"category">,
 actor:Pick<Profile,"id"|"role"|"active"|"permissions">|null|undefined,
):boolean {
 return hasPermission(actor,"files.use_stylist_library")&&
  task.status==="stylist"&&
  workflowStageForTask({...task,creator_id:null,designer_id:null})==="styling.active";
}
