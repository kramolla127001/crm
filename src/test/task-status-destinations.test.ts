import {describe,expect,it} from "vitest";
import {
 TASK_STATUS_DESTINATIONS,currentTaskStatusDestination,
 statusDestinationAction,statusInPlaceAction,statusDestinationUnavailableReason,statusDestinationMatchesCategory,
} from "@/lib/task-status-destinations";
import {MAIN_STATUSES,TASK_STATUSES,type Profile,type Task,type TaskAction,type TaskStatus} from "@/lib/types";
import {availableActions} from "@/lib/permissions";
import {statusOptionsByMainStatus,workflowStageForTask} from "@/lib/workflow-columns";
import {sidebarSelects} from "@/lib/task-detail-selects";

const actor=(id:string,role:string,permissions:string[]=[]):Profile=>({
 id,role,active:true,permissions,full_name:id,telegram:null,
});
const task=(status:TaskStatus,options:Partial<Task>={}):Task=>({
 id:"t",number:1,status,version:1,created_by:"manager",creator_id:null,
 stylist_id:null,designer_id:null,current_cycle:1,stylist_reviewed_cycle:1,
 category:{route:"testing"} as NonNullable<Task["category"]>, ...options,
} as Task);
const supervisor=actor("head","production_head",["tasks.status_override"]);

describe("All selectable status and substage destinations",()=>{
 it("covers every live Kanban destination without offering archive Done columns",()=>{
  expect(TASK_STATUS_DESTINATIONS).toHaveLength(14);
  const base=task("to_do");
  const grouped=statusOptionsByMainStatus(TASK_STATUS_DESTINATIONS,base);
  expect(grouped.map(g=>g.main)).toEqual([...MAIN_STATUSES]);
  expect(grouped.map(g=>g.options.length)).toEqual([1,2,1,2,2,2,2,1,1]);
  expect(TASK_STATUS_DESTINATIONS.every(d=>!d.value.endsWith(".done"))).toBe(true);
 });
 it("shows only category-compatible status choices to a supervisor",()=>{
  const t=task("to_do");
  const menu=sidebarSelects(t,supervisor,[],["change_status"]).status;
  expect(menu.options.map(o=>o.value)).toEqual(TASK_STATUS_DESTINATIONS
   .filter(o=>statusDestinationMatchesCategory(o.value,t.category?.route) &&
     (o.value===currentTaskStatusDestination(t) ||
      !!statusDestinationAction(t,supervisor,["change_status"],o.value)))
   .map(o=>o.value));
  expect(menu.options.find(o=>o.value==="styling.active")).toBeUndefined();
  expect(menu.options.find(o=>o.value==="design.queue")).toBeUndefined();
  expect(menu.options.find(o=>o.value==="testing.queue")?.disabled).not.toBe(true);
  expect(menu.options.find(o=>o.value==="rework")).toBeUndefined();
  expect(menu.options.find(o=>o.value==="design_rework")).toBeUndefined();
  expect(menu.editable).toBe(true);
 });
 it("keeps both styling queue and active visible and selects precisely the current one",()=>{
  const specialist=actor("stylist","stylist",["styling.finish","styling.claim"]);
  const base=task("stylist",{stylist_id:"stylist",workflow_stage_id:"styling.queue"});
  expect(currentTaskStatusDestination(base)).toBe("styling.queue");
  expect(statusDestinationAction(base,specialist,["claim_stylist"],"styling.active"))
   .toBe("claim_stylist");
  const active={...base,workflow_stage_id:"styling.active"} as Task;
  expect(currentTaskStatusDestination(active)).toBe("styling.active");
  expect(statusDestinationAction(active,specialist,["finish_stylist"],"styling.queue"))
   .toBeNull();
  expect(statusDestinationAction(active,supervisor,["change_status"],"styling.queue"))
   .toBe("change_status");
 });
 it("preserves design and testing queues as distinct selectable substages",()=>{
  const design=task("ready",{category:{route:"design"} as NonNullable<Task["category"]>});
  expect(workflowStageForTask(design)).toBe("design.queue");
  expect(currentTaskStatusDestination(design)).toBe("design.queue");
  const testing=task("ready",{category:{route:"testing"} as NonNullable<Task["category"]>});
  expect(currentTaskStatusDestination(testing)).toBe("testing.queue");
  expect(statusDestinationAction(design,supervisor,["change_status"],"testing.queue"))
   .toBeNull();
  expect(statusDestinationAction(testing,supervisor,["change_status"],"design.queue"))
   .toBeNull();
  expect(statusDestinationAction(task("to_do",{category:design.category!}),supervisor,
   ["change_status"],"design.queue")).toBe("change_status");
 });
 it("never changes to rework with an override, only by the reviewer rejection command",()=>{
  const t=task("review");
  expect(statusDestinationAction(t,supervisor,["change_status"],"rework")).toBeNull();
  const reviewer=actor("manager","sales_manager",["ai.reject"]);
  expect(statusDestinationAction(t,reviewer,["reject_ai"],"rework")).toBe("reject_ai");
  expect(statusDestinationAction(task("design_review"),reviewer,["reject_ai"],"design_rework"))
   .toBeNull();
  const designerReviewer=actor("head","production_head",["design.reject"]);
  expect(statusDestinationAction(task("design_review",{category:{route:"design"} as NonNullable<Task["category"]>}),designerReviewer,["reject_design"],"design_rework"))
   .toBe("reject_design");
 });
 it("uses genuine workflow actions where available, preserving approvals and snapshots",()=>{
  const reviewer=actor("manager","sales_manager",["ai.approve"]);
  expect(statusDestinationAction(task("review"),reviewer,["approve_ai"],"testing.queue"))
   .toBe("approve_ai");
  const designLead=actor("head","production_head",["design.approve","tasks.status_override"]);
  expect(statusDestinationAction(task("design_review",{category:{route:"design"} as NonNullable<Task["category"]>}),designLead,
   ["approve_design","change_status"],"completed")).toBe("approve_design");
  const testLead=actor("manager","sales_manager",["testing.finish"]);
  const testing=task("testing",{manager_id:"manager"});
  expect(statusDestinationAction(testing,testLead,["finish_test"],"completed"))
   .toBe("finish_test");
 });
 it("matches role-granted Kanban handoffs to and from the stylist queue",()=>{
  const creator=actor("creator","creator",["styling.request","tasks.claim"]);
  const assigned=task("stylist",{stylist_id:"worker",workflow_stage_id:"styling.active"});
  const manager=actor("manager","sales_manager",["tasks.assign_stylist"]);
  expect(statusDestinationAction(task("to_do",{current_cycle:0}),creator,["set_stylist"],"styling.queue"))
   .toBe("route_styling");
  expect(statusDestinationAction(assigned,manager,[],"styling.queue"))
   .toBe("route_styling");
  const stylist=actor("stylist","stylist",["styling.claim","styling.finish"]);
  const unassigned=task("stylist",{stylist_id:null,workflow_stage_id:"styling.queue"});
  expect(statusDestinationAction(unassigned,stylist,["claim_stylist"],"styling.active"))
   .toBe("claim_stylist");
  expect(sidebarSelects(unassigned,stylist,[],["claim_stylist"]).status
   .options.find(option=>option.value==="styling.active")?.disabled).not.toBe(true);
 });
 it("supports Kanban self-claim in the same status without allowing arbitrary reassignment",()=>{
  const creator=actor("creator","creator",["tasks.claim"]);
  const designer=actor("designer","designer",["design.claim","design.submit"]);
  const freeCreator=task("in_progress",{creator_id:null});
  const freeDesign=task("design",{designer_id:null,category:{route:"design"} as NonNullable<Task["category"]>});
  expect(statusInPlaceAction(freeCreator,creator,["claim"],"claim.creator")).toBe("claim");
  expect(statusInPlaceAction(freeDesign,designer,["claim_design"],"claim.design")).toBe("claim_design");
  expect(statusInPlaceAction({...freeCreator,creator_id:"someone"},creator,["claim"],"claim.creator")).toBeNull();
  expect(statusInPlaceAction({...freeDesign,designer_id:"someone"},designer,["claim_design"],"claim.design")).toBeNull();
  expect(statusInPlaceAction(freeCreator,creator,[],"claim.creator")).toBeNull();
  expect(statusInPlaceAction(freeDesign,designer,["claim_design"],"claim.creator")).toBeNull();
  expect(sidebarSelects(freeCreator,creator,[],["claim"]).status.options
   .some(option=>option.value==="claim.creator"&&!option.disabled)).toBe(true);
  expect(sidebarSelects(freeDesign,designer,[],["claim_design"]).status.options
   .some(option=>option.value==="claim.design"&&!option.disabled)).toBe(true);
 });
 it("lets the assigned queue be reset from Status when Kanban permits it",()=>{
  const manager=actor("manager","sales_manager",["tasks.assign_stylist"]);
  const queued=task("stylist",{workflow_stage_id:"styling.queue",stylist_id:"another"});
  expect(statusInPlaceAction(queued,manager,[],"route.styling"))
   .toBe("route_styling");
  const options=sidebarSelects(queued,manager,[],[]).status;
  expect(options.options.find(option=>option.value==="route.styling"))
   .toEqual({value:"route.styling",label:"Снять назначение стилиста"});
  expect(statusInPlaceAction({...queued,stylist_id:null},manager,[],"route.styling"))
   .toBeNull();
 });
 it("shows a clear reason for unavailable routes and assignments",()=>{
  const t=task("to_do");
  expect(statusDestinationUnavailableReason(t,supervisor,["change_status"],"styling.active"))
   .toContain("назначьте стилиста");
  expect(statusDestinationUnavailableReason(t,supervisor,["change_status"],"design.queue"))
   .toContain("«Дизайн»");
 });
 it("prevents manual status overrides from crossing category routes",()=>{
  const design=task("to_do",{category:{route:"design"} as NonNullable<Task["category"]>});
  const testing=task("to_do",{category:{route:"testing"} as NonNullable<Task["category"]>});
  for(const value of ["testing.queue","testing"]){
   expect(statusDestinationAction(design,supervisor,["change_status"],value)).toBeNull();
   expect(statusDestinationMatchesCategory(value,"design")).toBe(false);
  }
  for(const value of ["design.queue","design","design_review","design_rework"]){
   expect(statusDestinationAction(testing,supervisor,["change_status"],value)).toBeNull();
   expect(statusDestinationMatchesCategory(value,"testing")).toBe(false);
  }
  expect(statusDestinationMatchesCategory("review","testing")).toBe(true);
  expect(statusDestinationMatchesCategory("review","design")).toBe(true);
  expect(statusDestinationMatchesCategory("design",null)).toBe(false);
  expect(statusDestinationMatchesCategory("testing",null)).toBe(false);
 });
 it("never offers a forbidden or currently blocked destination for any role or status",()=>{
  const viewers=[
   actor("creator","creator",["tasks.claim","styling.request","ai.submit"]),
   actor("stylist","stylist",["styling.claim","styling.finish","styling.claim_review","styling.review"]),
   actor("designer","designer",["design.claim","design.submit"]),
   actor("head","production_head",["tasks.status_override","tasks.assign_stylist"]),
   actor("viewer","sales_manager",["tasks.view_own"]),
  ];
  for(const status of TASK_STATUSES){
   const row=task(status,{category:{route:status.startsWith("design")?"design":"testing"} as NonNullable<Task["category"]>,
    current_cycle:2,stylist_reviewed_cycle:null});
   for(const user of viewers){
    const actions=availableActions(row,user);
    // No stylist photo exists yet, so a styling handoff must be hidden.
    const menu=sidebarSelects(row,user,[],actions,{stylistHasPhoto:false}).status;
    const current=currentTaskStatusDestination(row);
    expect(menu.value).toBe(current);
    expect(menu.options.some(choice=>choice.value===current),`${status}/${user.role} current`).toBe(true);
    expect(menu.options.every(choice=>!choice.disabled),`${status}/${user.role} disabled`).toBe(true);
    expect(menu.editable,`${status}/${user.role} editable`).toBe(menu.options.length>1);
    for(const choice of menu.options){
     if(choice.value===current)continue;
     const authorized=statusInPlaceAction(row,user,actions,choice.value) ||
      statusDestinationAction(row,user,actions,choice.value,false);
     expect(authorized,`${status}/${user.role} must not offer ${choice.value}`).not.toBeNull();
    }
   }
  }
 });
 it("does not grant a workflow action to viewers without permissions",()=>{
  const viewer=actor("viewer","sales_manager");
  const menu=sidebarSelects(task("to_do"),viewer,[],[]).status;
  expect(menu.editable).toBe(false);
  expect(menu.options).toEqual([{value:"to_do",label:"К выполнению"}]);
 });
});
