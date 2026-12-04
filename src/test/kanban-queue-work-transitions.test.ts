import {describe,expect,it} from "vitest";
import {planWorkflowColumnTransition} from "@/lib/workflow-transitions";
import {workflowDropPayload} from "@/lib/workflow-drop-payload";
import {workflowStageForTask} from "@/lib/workflow-columns";
import type {Profile,Task} from "@/lib/types";

const actor=(id:string,role:string,permissions:string[]):Profile=>({
 id,role,permissions,active:true,full_name:role,telegram:null,
});
const admin=actor("admin","superuser",["*"]);
const stylist=actor("stylist-1","stylist",["styling.claim","styling.finish","files.upload_stylist"]);
const anotherStylist=actor("stylist-2","stylist",["styling.claim","styling.finish"]);
const creator=actor("creator-1","creator",["tasks.claim","styling.request"]);
const designer=actor("designer-1","designer",["design.claim","design.submit"]);
const manager=actor("manager-1","sales_manager",["testing.start","testing.finish"]);
const base={
 id:"task-1",number:136,status:"to_do",workflow_stage_id:"intake.todo",
 created_by:manager.id,manager_id:manager.id,creator_id:null,stylist_id:null,
 designer_id:null,version:7,current_cycle:0,design_cycle:0,priority:"Medium",
 category:{route:"design"},
} as Task;
const task=(overrides:Partial<Task>={}):Task=>({...base,...overrides});

describe("queue -> work Kanban transitions",()=>{
 it("routes intake into the actual styling queue, never straight into styling work",()=>{
  const intake=task({creator_id:creator.id});
  const queued=planWorkflowColumnTransition(intake,"styling.queue",creator);
  expect(queued).toEqual({action:"route_styling",immediate:true});
  expect(workflowDropPayload(intake,"styling.queue",queued!.action))
   .toEqual({expected_version:7});
  expect(planWorkflowColumnTransition(intake,"styling.active",creator)).toBeNull();
  expect(planWorkflowColumnTransition(intake,"manager.styling",admin))
   .toEqual({action:"route_styling",immediate:true});
 });

 it("keeps an authorized manager's queue reset available for an assigned stylist",()=>{
  const queued=task({status:"stylist",workflow_stage_id:"styling.queue",
   stylist_id:stylist.id});
  const plan=planWorkflowColumnTransition(queued,"styling.queue",admin);
  expect(plan).toEqual({action:"route_styling",immediate:true});
  expect(workflowDropPayload(queued,"styling.queue",plan!.action))
   .toEqual({expected_version:7});
  expect(planWorkflowColumnTransition(queued,"manager.styling",admin))
   .toEqual({action:"route_styling",immediate:true});
  expect(planWorkflowColumnTransition(
   {...queued,stylist_id:null},"styling.queue",admin,
  )).toBeNull();
 });
 it("allows a stylist to drag an unassigned queue task into work, claiming it",()=>{
  const waiting=task({status:"stylist",workflow_stage_id:"styling.queue"});
  const plan=planWorkflowColumnTransition(waiting,"styling.active",stylist);
  expect(plan).toEqual({action:"claim_stylist",immediate:true});
  expect(workflowDropPayload(waiting,"styling.active",plan!.action))
   .toEqual({advance:true});
 });

 it("allows the assigned stylist to advance explicitly without reassigning",()=>{
  const waiting=task({status:"stylist",workflow_stage_id:"styling.queue",
   stylist_id:stylist.id});
  expect(workflowStageForTask(waiting)).toBe("styling.queue");
  const plan=planWorkflowColumnTransition(waiting,"styling.active",stylist);
  expect(plan).toEqual({action:"claim_stylist",immediate:true});
  expect(planWorkflowColumnTransition(waiting,"styling.active",anotherStylist)).toBeNull();
 });

 it("lets a status-override manager start assigned stylist work without replacing the assignee",()=>{
  const waiting=task({status:"stylist",workflow_stage_id:"styling.queue",
   stylist_id:stylist.id});
  const plan=planWorkflowColumnTransition(waiting,"styling.active",admin);
  expect(plan).toEqual({action:"change_status",immediate:true});
  expect(workflowDropPayload(waiting,"styling.active",plan!.action)).toEqual({
   status:"stylist",workflow_stage_id:"styling.active",expected_version:7,
  });
  expect(waiting.stylist_id).toBe(stylist.id);
  expect(planWorkflowColumnTransition(
   {...waiting,workflow_stage_id:"styling.active"},"styling.active",admin,
  )).toBeNull();
  expect(planWorkflowColumnTransition(
   {...waiting,stylist_id:null},"styling.active",
   actor("observer","creator",["tasks.view_all"]),
  )).toBeNull();
 });

 it("uses creator claim for intake -> active rather than a generic status override",()=>{
  const intake=task();
  const plan=planWorkflowColumnTransition(intake,"creator.active",creator);
  expect(plan).toEqual({action:"claim",immediate:true});
  expect(workflowDropPayload(intake,"creator.active",plan!.action))
   .toEqual({advance:true});
  expect(planWorkflowColumnTransition(intake,"creator.active",admin))
   .toEqual({action:"claim",immediate:true});
 });

 it("uses design claim to start design-route work",()=>{
  const waiting=task({status:"ready",workflow_stage_id:"design.queue",
   category:{route:"design"} as NonNullable<Task["category"]>});
  const plan=planWorkflowColumnTransition(waiting,"design.active",designer);
  expect(plan).toEqual({action:"claim_design",immediate:true});
  expect(workflowDropPayload(waiting,"design.active",plan!.action))
   .toEqual({advance:true});
  expect(planWorkflowColumnTransition(waiting,"design.active",admin))
   .toEqual({action:"claim_design",immediate:true});
 });

 it("allows a status-override manager to advance work already assigned to a designer",()=>{
  const waiting=task({status:"ready",workflow_stage_id:"design.queue",designer_id:designer.id});
  const plan=planWorkflowColumnTransition(waiting,"design.active",admin);
  expect(plan).toEqual({action:"change_status",immediate:true});
  expect(workflowDropPayload(waiting,"design.active",plan!.action)).toEqual({
   status:"design",expected_version:7,
  });
  expect(waiting.designer_id).toBe(designer.id);
 });

 it("uses testing.start for testing queue -> working status",()=>{
  const waiting=task({status:"ready",workflow_stage_id:"testing.queue",
   category:{route:"testing"} as NonNullable<Task["category"]>});
  const plan=planWorkflowColumnTransition(waiting,"testing.active",manager);
  expect(plan).toEqual({action:"start_test",immediate:true});
  expect(workflowDropPayload(waiting,"testing.active",plan!.action)).toEqual({});
  expect(planWorkflowColumnTransition(waiting,"testing.active",admin))
   .toEqual({action:"start_test",immediate:true});
 });

 it("blocks design/testing cross-route drops even with override rights",()=>{
  const designTask=task({status:"ready",workflow_stage_id:"design.queue",
   category:{route:"design"} as NonNullable<Task["category"]>});
  const testTask=task({status:"ready",workflow_stage_id:"testing.queue",
   category:{route:"testing"} as NonNullable<Task["category"]>});
  for(const destination of ["testing.queue","testing.active","manager.testing"] as const)
   expect(planWorkflowColumnTransition(designTask,destination,admin)).toBeNull();
  for(const destination of ["design.queue","design.active","design.review","manager.design"] as const)
   expect(planWorkflowColumnTransition(testTask,destination,admin)).toBeNull();
 });

 it("keeps styling active restricted until a specialist is assigned or explicitly claims",()=>{
  const waiting=task({status:"stylist",workflow_stage_id:"styling.queue",stylist_id:null});
  const managerWithoutClaim=actor("supervisor","sales_manager",["tasks.assign_stylist"]);
  expect(planWorkflowColumnTransition(waiting,"styling.active",managerWithoutClaim))
   .toBeNull();
  expect(planWorkflowColumnTransition(waiting,"styling.active",stylist))
   .toEqual({action:"claim_stylist",immediate:true});
 });
});
