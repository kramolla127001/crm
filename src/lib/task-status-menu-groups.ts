import {MAIN_STATUS_LABELS,statusOptionsByMainStatus,workflowStageForTask,type WorkflowTask} from "./workflow-columns";
import type {MainStatus} from "./types";
import {statusDestinationMatchesCategory} from "./task-status-destinations";

/** Consistent display titles for both the dropdown and task status tags.
 * Null means the single option is already self-explanatory.
 * Internal main-status names and transition rules stay unchanged.
 */
export const TASK_STATUS_SECTION_HEADINGS:Record<MainStatus,string|null>={
 to_do:null,
 styling:"У стилиста",
 creator_work:"У креатора",
 creator_review:"У креатора",
 design_work:"У дизайнера",
 design_review:"У дизайнера",
 testing_work:"У тестировщика",
 completed:null,
 cancelled:null,
};

export function taskStatusTagHeading(main:MainStatus):string {
 return TASK_STATUS_SECTION_HEADINGS[main]??MAIN_STATUS_LABELS[main];
}

/** Only the status selector's visual sections; no workflow or permission changes. */
export function statusOptionsByMenuSection<T extends {value:string}>(
 options:readonly T[],task:WorkflowTask,
):{key:string;heading:string|null;options:T[]}[] {
 const grouped=statusOptionsByMainStatus(
  options.filter(option=>option.value===workflowStageForTask(task) ||
   statusDestinationMatchesCategory(option.value,task.category?.route)),task);
 const optionsFor=(...mains:MainStatus[]):T[]=>mains.flatMap(
  main=>grouped.find(group=>group.main===main)?.options??[]);
 return [
  {key:"to_do",heading:null,options:optionsFor("to_do")},
  {key:"styling",heading:TASK_STATUS_SECTION_HEADINGS.styling,options:optionsFor("styling")},
  {key:"creator",heading:TASK_STATUS_SECTION_HEADINGS.creator_work,options:optionsFor("creator_work","creator_review")},
  {key:"design",heading:TASK_STATUS_SECTION_HEADINGS.design_work,options:optionsFor("design_work","design_review")},
  {key:"testing",heading:TASK_STATUS_SECTION_HEADINGS.testing_work,options:optionsFor("testing_work")},
  {key:"completed",heading:null,options:optionsFor("completed")},
  {key:"cancelled",heading:null,options:optionsFor("cancelled")},
 ].filter(group=>group.options.length>0);
}
