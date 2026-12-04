import type {Task} from "./types";

/** A change of status, Kanban substage or current visit remounts the stage
 * accordions, opening the new active visit and closing previous expansions.
 */
export function taskStageFeedKey(
 task:Pick<Task,"id"|"status"|"workflow_stage_id">,
 currentVisitId?:string,
):string {
 return [task.id,task.status,task.workflow_stage_id??"none",currentVisitId??"current"].join(":");
}

/** Use the committed task-command response before the independent task and
 * history refetches settle. Only the workflow identity is synchronized here;
 * the authorized full read remains the source of all other task information.
 */
export function confirmedTaskStage(
 current:Task|null|undefined,
 confirmed:Task|null|undefined,
 taskId:string,
):Task|null|undefined {
 if(!current||!confirmed||current.id!==taskId||confirmed.id!==taskId)return current;
 if(!Number.isFinite(confirmed.version)||confirmed.version<current.version)return current;
 return {
  ...current,
  status:confirmed.status,
  workflow_stage_id:confirmed.workflow_stage_id===undefined
   ?current.workflow_stage_id:confirmed.workflow_stage_id,
  ...(confirmed.main_status!==undefined?{main_status:confirmed.main_status}:{}),
  version:confirmed.version,
  updated_at:confirmed.updated_at,
 };
}
