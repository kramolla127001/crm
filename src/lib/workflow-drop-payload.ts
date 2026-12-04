import {testingCompletionPayload} from "./testing-completion";
import {columnDropStatus,type WorkflowColumnId} from "./workflow-columns";
import type {Task,TaskAction} from "./types";

/** Share one payload builder across all Kanban drop destinations.
 * Some subcolumns share a global status and need workflow_stage_id as well. */
export function workflowDropPayload(
 task:Pick<Task,"status"|"version"|"testing_notes">,
 column:WorkflowColumnId,
 action:TaskAction,
):Record<string,unknown> {
 if(action==="change_status"){
  const target=columnDropStatus(column);
  if(!target)throw new Error("Недоступный целевой этап");
  return {
   status:target,
   expected_version:task.version,
   ...(column==="styling.active"&&task.status==="stylist"
    ?{workflow_stage_id:"styling.active"}:{}),
  };
 }
 if(action==="route_styling")return {expected_version:task.version};
 if(action==="claim"||action==="claim_stylist"||action==="claim_design")
  return {advance:true};
 if(action==="set_stylist")return {required:true};
 if(action==="finish_test")
  return testingCompletionPayload({notes:task.testing_notes??""});
 return {};
}
