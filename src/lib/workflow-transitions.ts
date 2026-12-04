import {availableActions,hasPermission} from "./permissions";
import {planKanbanTransition, type KanbanTransition} from "./kanban-transition";
import {
 AGGREGATE_DROP_DESTINATIONS,columnDropStatus,workflowStageForTask,
 type WorkflowColumnId,
} from "./workflow-columns";
import type {Profile,Task} from "./types";

/** A personal board's queue and its working column can share tasks.status.
 * Prefer a real workflow action to an audited manual status override. */
export function planWorkflowColumnTransition(
 task:Task,column:WorkflowColumnId,actor:Profile,
):KanbanTransition|null {
 const available=availableActions(task,actor);
 const canOverride=available.includes("change_status");

 // The summary and the personal queue share the same first-stage destination.
 // In either case the specialist assignment is cleared by route_styling.
 if(column==="manager.styling" || column==="styling.queue"){
  if(task.status==="stylist"){
   if(workflowStageForTask(task)==="styling.queue" && !task.stylist_id)return null;
   return task.stylist_id && (
    hasPermission(actor,"tasks.assign_stylist") ||
    hasPermission(actor,"tasks.assign") ||
    hasPermission(actor,"workflow.override")
   ) ? {action:"route_styling",immediate:true}:null;
  }
  if((task.status==="to_do"||task.status==="in_progress") &&
    (available.includes("set_stylist")||canOverride))
   return {action:"route_styling",immediate:true};
  return null;
 }

 const entry=AGGREGATE_DROP_DESTINATIONS[column];
 if(entry)return planWorkflowColumnTransition(task,entry,actor);

 // Work columns are category-specific even for users with status override.
 // Moving between Design and Testing would silently corrupt the route.
 if((column==="design.queue"||column==="design.active"||column==="design.review") &&
    task.category?.route!=="design")return null;
 if((column==="testing.queue"||column==="testing.active") &&
    task.category?.route!=="testing")return null;

 if(column==="styling.active"){
  // Active styling is reached from its queue, never directly from intake.
  if(task.status!=="stylist" || workflowStageForTask(task)!=="styling.queue")
   return null;
  // A stylist explicitly starts their own work; a manager with the dedicated
  // status-override privilege may start an already assigned specialist without
  // changing the assignee. Unassigned tasks must first be claimed.
  if((!task.stylist_id || task.stylist_id===actor.id) &&
     available.includes("claim_stylist"))
   return {action:"claim_stylist",immediate:true};
  return task.stylist_id && canOverride
   ? {action:"change_status",immediate:true}:null;
 }

 if(column==="creator.active"){
  if(task.status==="to_do" && available.includes("claim"))
   return {action:"claim",immediate:true};
  if(task.status==="in_progress" && !task.creator_id &&
     available.includes("claim"))
   return {action:"claim",immediate:true};
 }

 if(column==="design.active"){
  if(task.status==="ready" && available.includes("claim_design"))
   return {action:"claim_design",immediate:true};
  if(task.status==="ready" && task.designer_id && canOverride)
   return {action:"change_status",immediate:true};
  if(task.status==="design" && !task.designer_id &&
     available.includes("claim_design"))
   return {action:"claim_design",immediate:true};
  // An unassigned design queue must be claimed, not force-advanced.
  if(task.status==="ready" && !task.designer_id)return null;
 }

 if(column==="testing.active" && task.status==="ready" &&
    available.includes("start_test"))
  return {action:"start_test",immediate:true};

 const target=columnDropStatus(column);
 return target ? planKanbanTransition(task,target,actor):null;
}
