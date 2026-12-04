import {planKanbanTransition} from "./kanban-transition";
import {planWorkflowColumnTransition} from "./workflow-transitions";
import {workflowStageForTask} from "./workflow-columns";
import {STYLIST_PHOTO_REQUIRED_MESSAGE} from "./stylist-handoff";
import type {Profile,Task,TaskAction,TaskStatus} from "./types";

/** A complete nine-parent catalog of selectable LIVE Kanban destinations.
 * Distinct values for design/testing queues avoid the old ambiguous "ready".
 * Review and rework are different substates inside one review column.
 * Department *.done archives are snapshots, never selectable statuses.
 */
export const TASK_STATUS_DESTINATIONS = [
 {value:"to_do",status:"to_do",label:"К выполнению"},
 {value:"styling.queue",status:"stylist",label:"Стилизация: К выполнению"},
 {value:"styling.active",status:"stylist",label:"Стилизация: В работе"},
 {value:"in_progress",status:"in_progress",label:"AI-креатор: В работе"},
 {value:"review",status:"review",label:"AI-креатор: На проверке"},
 {value:"rework",status:"rework",label:"AI-креатор: На доработке"},
 {value:"design.queue",status:"ready",label:"Дизайн: К выполнению"},
 {value:"design",status:"design",label:"Дизайн: В работе"},
 {value:"design_review",status:"design_review",label:"Дизайн: На проверке"},
 {value:"design_rework",status:"design_rework",label:"Дизайн: На доработке"},
 {value:"testing.queue",status:"ready",label:"Тестирование: К тестированию"},
 {value:"testing",status:"testing",label:"Тестирование: В работе"},
 {value:"completed",status:"completed",label:"Завершено"},
 {value:"cancelled",status:"cancelled",label:"Отменено"},
] as const satisfies readonly {value:string;status:TaskStatus;label:string}[];

export type TaskStatusDestination=typeof TASK_STATUS_DESTINATIONS[number]["value"];

/** Kanban also supports a few same-status moves: claiming an unassigned
 * worker card or clearing an already queued stylist assignment.
 * Render those actions within Status without inventing a new task status.
 */
export const TASK_STATUS_IN_PLACE_CHOICES=[
 {value:"route.styling",label:"Снять назначение стилиста",status:"styling.queue",column:"styling.queue",action:"route_styling"},
 {value:"claim.creator",label:"Взять в работу",status:"in_progress",column:"creator.active",action:"claim"},
 {value:"claim.design",label:"Взять в работу",status:"design",column:"design.active",action:"claim_design"},
] as const;
export type TaskStatusInPlaceChoice=typeof TASK_STATUS_IN_PLACE_CHOICES[number]["value"];

export function statusInPlaceAction(
 task:Task,actor:Profile,actions:readonly TaskAction[],value:string,
):"claim"|"claim_design"|"route_styling"|null{
 const choice=TASK_STATUS_IN_PLACE_CHOICES.find(option=>option.value===value);
 if(!choice||currentTaskStatusDestination(task)!==choice.status ||
  !statusDestinationMatchesCategory(choice.status,task.category?.route)||
  (choice.action!=="route_styling"&&!actions.includes(choice.action)))return null;
 const plan=planWorkflowColumnTransition(task,choice.column,actor);
 return plan?.action===choice.action?choice.action:null;
}

/** Filter out route-incompatible design/testing destinations rather than disabling them. */
const DESIGN_DESTINATIONS=new Set<string>(["design.queue","design","design_review","design_rework"]);
const TESTING_DESTINATIONS=new Set<string>(["testing.queue","testing"]);

export function statusDestinationMatchesCategory(value:string,route:string|null|undefined):boolean {
 if(DESIGN_DESTINATIONS.has(value))return route==="design";
 if(TESTING_DESTINATIONS.has(value))return route==="testing";
 return true;
}

export function currentTaskStatusDestination(task:Task):TaskStatusDestination {
 if(task.status==="stylist"||task.status==="ready")
  return workflowStageForTask(task) as TaskStatusDestination;
 return task.status;
}

/** UI planning never authorizes a write. The PostgreSQL transition independently
 * validates actions, assignments, category route, selected photos and RBAC.
 */
export function statusDestinationAction(
 task:Task,actor:Profile,actions:readonly TaskAction[],value:string,
 stylistHasPhoto?:boolean,
):TaskAction|null {
 const target=TASK_STATUS_DESTINATIONS.find(option=>option.value===value);
 if(!target||!statusDestinationMatchesCategory(value,task.category?.route)||
    currentTaskStatusDestination(task)===value)return null;
 // Present but disable a handoff while the media query proves no photo exists.
 // The PostgreSQL trigger also protects Kanban drags and direct status changes.
 if(task.status==="stylist"&&target.status==="in_progress"&&stylistHasPhoto===false)return null;
 const override=actions.includes("change_status");
 if(value==="styling.queue"){
  // The board's shared styling queue uses route_styling even when the
  // employee has assignment rights rather than the status override grant.
  const drop=planWorkflowColumnTransition(task,"styling.queue",actor);
  if(drop?.action==="route_styling")return "route_styling";
  return override?"change_status":null;
 }
 if(value==="styling.active"){
  // An unassigned stylist queue can be claimed from the status selector,
  // just as it can be claimed by dropping into styling.active on Kanban.
  const drop=planWorkflowColumnTransition(task,"styling.active",actor);
  if(drop?.action==="claim_stylist"&&actions.includes("claim_stylist"))
   return "claim_stylist";
  if(!task.stylist_id)return null;
  return override?"change_status":null;
 }
 // Rework is never granted by tasks.status_override.
 if(value==="rework"||value==="design_rework"){
  const plan=planKanbanTransition(task,target.status,actor);
  return plan&&actions.includes(plan.action)?plan.action:null;
 }
 // Prefer real workflow actions whenever available: approvals, testing
 // completion and photo submissions create the correct audit/snapshot records.
 if(target.status==="review"&&task.status==="rework"&&actions.includes("submit_ai"))
  return "submit_ai";
 if(target.status==="in_progress"&&task.status==="stylist"&&actions.includes("finish_stylist"))
  return "finish_stylist";
 // The same personal Kanban planner owns department entry and workflow
 // actions, including direct work-column claims and the audit transitions.
 const personalColumn={
  to_do:"intake.todo",
  in_progress:"creator.active",review:"creator.review",
  "design.queue":"design.queue",design:"design.active",
  design_review:"design.review",
  "testing.queue":"testing.queue",testing:"testing.active",
  completed:"global.completed",cancelled:"global.cancelled",
 } as const;
 const column=personalColumn[value as keyof typeof personalColumn];
 if(column){
  const drop=planWorkflowColumnTransition(task,column,actor);
  if(drop&&drop.action!=="change_status"&&actions.includes(drop.action))
   return drop.action;
 }
 const plan=planKanbanTransition(task,target.status,actor);
 if(plan&&plan.action!=="change_status"&&actions.includes(plan.action))return plan.action;
 return override?"change_status":null;
}

/** Inform the user why a visible destination cannot be chosen. */
export function statusDestinationUnavailableReason(
 task:Task,actor:Profile,actions:readonly TaskAction[],value:string,
 stylistHasPhoto?:boolean,
):string {
 if(task.status==="stylist"&&value==="in_progress"&&stylistHasPhoto===false)
  return STYLIST_PHOTO_REQUIRED_MESSAGE;
 if(value==="styling.active"&&!task.stylist_id)return "Сначала назначьте стилиста";
 if(!statusDestinationMatchesCategory(value,task.category?.route))
  return DESIGN_DESTINATIONS.has(value)
   ?"Для этого этапа требуется категория с маршрутом «Дизайн»"
   :"Для этого этапа требуется категория с маршрутом «Тестирование»";
 if(value==="rework"||value==="design_rework")
  return "Доработка назначается только при проверке фотографий с указанием причины";
 if(value==="styling.queue"&&task.status==="stylist")
  return "Возврат в очередь доступен сотрудникам с правом смены статуса";
 if(value==="styling.queue"&&task.stylist_id)
  return "Прямой перевод в очередь требует завершить текущий этап или освободить назначение";
 if(task.status==="completed"||task.status==="cancelled")
  return "Для повторного открытия необходимы права смены статуса";
 if(!actor.active)return "Учётная запись неактивна";
 if(!actions.length)return "Нет разрешения на изменение статуса";
 return "Переход на этот этап недоступен для вашей роли или текущего состояния заявки";
}
