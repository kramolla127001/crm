import {describe,expect,it} from "vitest";
import {planWorkflowColumnTransition} from "@/lib/workflow-transitions";
import type {Profile,Task,TaskStatus} from "@/lib/types";
const me=(role:string,permissions:string[]):Profile=>({
 id:"worker",role,active:true,full_name:"Worker",telegram:null,permissions,
} as Profile);
const task=(status:TaskStatus,patch:Partial<Task>={}):Task=>({
 id:"task-1",number:1,status,created_by:"worker",manager_id:null,
 creator_id:null,stylist_id:null,designer_id:null,current_cycle:0,
 category:{route:"testing"},...patch,
} as Task);

describe("Personal board queue and work columns",()=>{
 it("allows stylist to claim an unassigned styling task by moving into В работе",()=>{
  const user=me("stylist",["styling.claim","styling.finish"]);
  expect(planWorkflowColumnTransition(task("stylist"),"styling.active",user))
   .toEqual({action:"claim_stylist",immediate:true});
  expect(planWorkflowColumnTransition(task("stylist",{stylist_id:"other"}),"styling.active",user))
   .toBeNull();
 });
 it("starts an assigned stylist only on explicit drag from the styling queue",()=>{
  const user=me("stylist",["styling.finish"]);
  const assigned=task("stylist",{stylist_id:user.id, workflow_stage_id:"styling.queue"});
  expect(planWorkflowColumnTransition(assigned,"styling.active",user))
   .toEqual({action:"claim_stylist",immediate:true});
  expect(planWorkflowColumnTransition({...assigned,workflow_stage_id:"styling.active"},"styling.active",user))
   .toBeNull();
 });
 it("lets a creator move from shared К выполнению straight to personal В работе",()=>{
  const creator=me("creator",["tasks.claim","tasks.view_queue"]);
  expect(planWorkflowColumnTransition(task("to_do"),"creator.active",creator))
   .toEqual({action:"claim",immediate:true});
  expect(planWorkflowColumnTransition(task("to_do",{creator_id:"another-creator"}),"creator.active",creator))
   .toBeNull();
 });
 it("allows an unassigned AI task to move into В работе by self-claim",()=>{
  const user=me("creator",["tasks.claim"]);
  expect(planWorkflowColumnTransition(task("in_progress"),"creator.active",user))
   .toEqual({action:"claim",immediate:true});
  expect(planWorkflowColumnTransition(task("in_progress",{creator_id:"other"}),"creator.active",user))
   .toBeNull();
 });
 it("keeps design route and testing route distinct",()=>{
  const designer=me("designer",["design.claim","design.submit"]);
  const manager=me("sales_manager",["testing.start"]);
  const designReady=task("ready",{category:{route:"design"} as NonNullable<Task["category"]>});
  expect(planWorkflowColumnTransition(designReady,"design.active",designer))
   .toEqual({action:"claim_design",immediate:true});
  expect(planWorkflowColumnTransition(designReady,"testing.active",manager)).toBeNull();
  expect(planWorkflowColumnTransition(task("ready"),"testing.active",manager))
   .toEqual({action:"start_test",immediate:true});
 });
 it("routes summary Styling to the first unassigned К выполнению stage",()=>{
  const creator=me("creator",["tasks.claim","styling.request"]);
  expect(planWorkflowColumnTransition(task("to_do"),"manager.styling",creator))
   .toEqual({action:"route_styling",immediate:true});
  expect(planWorkflowColumnTransition(task("in_progress",{creator_id:"worker"}),"manager.styling",creator))
   .toEqual({action:"route_styling",immediate:true});
  expect(planWorkflowColumnTransition(task("review",{creator_id:"worker"}),"manager.styling",creator))
   .toBeNull();
  expect(planWorkflowColumnTransition(task("in_progress",{creator_id:"other"}),"manager.styling",creator))
   .toBeNull();
  const manager=me("production_head",["tasks.assign_stylist"]);
  // An already-unassigned styling request is already at the summary entry.
  expect(planWorkflowColumnTransition(task("stylist"),"manager.styling",manager)).toBeNull();
  // Re-entry resets an assigned stylist to the shared styling queue.
  expect(planWorkflowColumnTransition(task("stylist",{stylist_id:"stylist-a"}),"manager.styling",manager))
   .toEqual({action:"route_styling",immediate:true});
 });
 it("routes other summaries to authorized department-entry transitions",()=>{
  const creator=me("creator",["tasks.claim"]);
  expect(planWorkflowColumnTransition(task("to_do"),"manager.creator",creator))
   .toEqual({action:"claim",immediate:true});
  const reviewer=me("production_head",["ai.approve"]);
  const design=task("review",{category:{route:"design"} as NonNullable<Task["category"]>});
  expect(planWorkflowColumnTransition(design,"manager.design",reviewer))
   .toEqual({action:"approve_ai",immediate:true});
  expect(planWorkflowColumnTransition(design,"manager.testing",reviewer)).toBeNull();
  const testing=task("review",{category:{route:"testing"} as NonNullable<Task["category"]>});
  expect(planWorkflowColumnTransition(testing,"manager.testing",reviewer))
   .toEqual({action:"approve_ai",immediate:true});
  expect(planWorkflowColumnTransition(testing,"manager.design",reviewer)).toBeNull();
  expect(planWorkflowColumnTransition(task("testing"),"manager.testing",reviewer)).toBeNull();
 });
 it("never uses a summary to jump into an unrelated category or complete a phase without permission",()=>{
  const creator=me("creator",["tasks.claim"]);
  expect(planWorkflowColumnTransition(task("to_do"),"manager.design",creator)).toBeNull();
  expect(planWorkflowColumnTransition(task("to_do"),"manager.testing",creator)).toBeNull();
  const manager=me("sales_manager",["testing.start"]);
  expect(planWorkflowColumnTransition(task("ready",{category:{route:"design"} as NonNullable<Task["category"]>}),
   "manager.testing",manager)).toBeNull();
  expect(planWorkflowColumnTransition(task("ready",{category:{route:"testing"} as NonNullable<Task["category"]>}),
   "manager.design",manager)).toBeNull();
  // Summary testing is already at its entry queue and must not start testing implicitly.
  expect(planWorkflowColumnTransition(task("ready"),"manager.testing",manager)).toBeNull();
 });
 it("never lets a drop mutate completed snapshots or bypass an unauthorized handoff",()=>{
  const power=me("superuser",[]);
  for(const col of ["styling.done","creator.done","design.done","testing.done"] as const)
   expect(planWorkflowColumnTransition(task("stylist"),col,power)).toBeNull();
  const creator=me("creator",["tasks.claim"]);
  expect(planWorkflowColumnTransition(task("to_do"),"manager.styling",creator)).toBeNull();
 });
 it("cannot claim an occupied task merely by seeing its department column",()=>{
  const creator=me("creator",["tasks.view_styling_pipeline","tasks.view_queue","tasks.claim"]);
  expect(planWorkflowColumnTransition(task("stylist",{stylist_id:"stylist"}),"styling.active",creator))
   .toBeNull();
 });
});
