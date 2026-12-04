import { describe, expect, it } from "vitest";
import { availableActions, needsMyAction, uploadableKinds } from "@/lib/permissions";
import { planKanbanTransition } from "@/lib/kanban-transition";
import type { Profile, Task } from "@/lib/types";

function actor(id: string, role: string, permissions: string[]): Profile {
 return {id,role,permissions,active:true,full_name:role,telegram:null};
}
const creator=actor("creator","creator",["styling.request","ai.submit","files.upload_ai"]);
const stylist=actor("stylist-a","stylist",["styling.claim","styling.finish","files.upload_stylist"]);
const designer=actor("designer-a","designer",["design.claim","design.submit","files.upload_design"]);
const otherStylist=actor("stylist-b","stylist",["styling.claim","styling.finish","files.upload_stylist"]);
const otherDesigner=actor("designer-b","designer",["design.claim","design.submit","files.upload_design"]);
const head=actor("head","production_head",["tasks.assign","workflow.override","styling.request"]);
const base={id:"task",status:"in_progress",creator_id:"creator",stylist_id:null,designer_id:null,
 current_cycle:0,design_cycle:0,created_by:"sales",priority:"Medium"} as Task;
const task=(patch:Partial<Task>)=>({...base,...patch});

describe("Separated workflow handoff and staff assignment",()=>{
 it("creator may route to the stylist queue but may never choose a person",()=>{
  const actions=availableActions(task({status:"in_progress"}),creator);
  expect(actions).toContain("set_stylist");
  expect(actions).not.toContain("assign");
  expect(planKanbanTransition(task({status:"in_progress"}),"stylist",creator))
   .toEqual({action:"set_stylist",immediate:true});
 });
 it("can grant designer reassignment without granting other task edits",()=>{
  const limited=actor("custom","custom",["tasks.assign_designer"]);
  expect(availableActions(task({status:"design"}),limited)).toContain("assign");
  expect(availableActions(task({status:"design"}),limited)).not.toContain("update");
 });
 it("a manager has explicit assignment permission independent of handoff",()=>{
  expect(availableActions(task({status:"in_progress"}),head)).toContain("assign");
 });
 it("unassigned styling queue can be claimed, not completed or uploaded",()=>{
  const queued=task({status:"stylist",stylist_id:null});
  expect(availableActions(queued,stylist)).toContain("claim_stylist");
  expect(availableActions(queued,stylist)).not.toContain("finish_stylist");
  expect(uploadableKinds(queued,stylist)).not.toContain("stylist_reference");
  expect(needsMyAction(queued,stylist)).toBe(true);
 });
 it("blocks ALL gallery uploads in later preparation queues for managers and superusers",()=>{
  const manager=actor("sales","sales_manager",["files.upload_manager"]);
  const admin=actor("root","superuser",["*"]);
  const intake=task({status:"to_do",created_by:manager.id});
  expect(uploadableKinds(intake,manager)).toEqual(["manager_reference"]);
  expect(uploadableKinds(intake,admin)).toEqual(["manager_reference"]);
  const queued=[
   task({status:"stylist",workflow_stage_id:"styling.queue",created_by:manager.id,stylist_id:stylist.id}),
   task({status:"ready",workflow_stage_id:"design.queue",created_by:manager.id,category:{route:"design"} as NonNullable<Task["category"]>}),
   task({status:"ready",workflow_stage_id:"testing.queue",created_by:manager.id,category:{route:"testing"} as NonNullable<Task["category"]>}),
  ];
  for(const candidate of queued){
   expect(uploadableKinds(candidate,manager)).toEqual([]);
   expect(uploadableKinds(candidate,admin)).toEqual([]);
  }
  expect(uploadableKinds(task({status:"stylist",workflow_stage_id:"styling.active",
   stylist_id:stylist.id,created_by:manager.id}),manager))
   .toEqual(["manager_reference"]);
 });
 it("blocks stylist uploads in queue even when assigned or holding override permissions",()=>{
  const waiting=task({status:"stylist",workflow_stage_id:"styling.queue",stylist_id:stylist.id});
  expect(uploadableKinds(waiting,stylist)).not.toContain("stylist_reference");
  const admin=actor("root","superuser",["*"]);
  expect(uploadableKinds(waiting,admin)).not.toContain("stylist_reference");
  expect(uploadableKinds({...waiting,workflow_stage_id:"styling.active"},stylist))
   .toContain("stylist_reference");
  expect(uploadableKinds({...waiting,workflow_stage_id:"styling.active"},admin))
   .toContain("stylist_reference");
 });
 it("allows review self-claim only when the stylist slot is vacant",()=>{
  const reviewer=actor("stylist-a","stylist",["styling.claim_review","styling.review"]);
  const review=task({status:"review",stylist_id:null,current_cycle:2,stylist_reviewed_cycle:null});
  const available=availableActions(review,reviewer);
  expect(available).toContain("claim_stylist");
  expect(available).not.toContain("stylist_review");
  expect(needsMyAction(review,reviewer)).toBe(true);
  const occupied=availableActions({...review,stylist_id:"stylist-b"},reviewer);
  expect(occupied).not.toContain("claim_stylist");
  expect(availableActions({...review,stylist_id:reviewer.id},reviewer))
   .not.toContain("claim_stylist");
  expect(availableActions({...review,stylist_id:"stylist-b",stylist_reviewed_cycle:2},reviewer))
   .not.toContain("claim_stylist");
  expect(occupied).not.toContain("stylist_review");
  expect(availableActions({...review,stylist_id:reviewer.id},reviewer)).toContain("stylist_review");
 });
 it("assigned stylist can only confirm AI photos, not reject them",()=>{
  const reviewer=actor("stylist-a","stylist",["styling.review"]);
  const elsewhere=actor("stylist-b","stylist",["styling.review"]);
  const review=task({status:"review",stylist_id:reviewer.id,current_cycle:2,
   stylist_reviewed_cycle:null});
  const allowed=availableActions(review,reviewer);
  expect(allowed).not.toContain("reject_ai");
  expect(allowed).toContain("stylist_review");
  expect(allowed).not.toContain("approve_ai"); // Approval remains the manager's right.
  expect(planKanbanTransition(review,"rework",reviewer)).toBeNull();
  expect(availableActions(review,elsewhere)).not.toContain("reject_ai");
  expect(planKanbanTransition(review,"rework",elsewhere)).toBeNull();
  expect(availableActions({...review,stylist_id:null},reviewer)).not.toContain("reject_ai");
  expect(availableActions(review,actor("stylist-a","stylist",[]))).not.toContain("reject_ai");
  expect(availableActions({...review,status:"in_progress"},reviewer)).not.toContain("reject_ai");
  // Stylist approval ends the decision for this cycle; only management
  // retains its independent rejection right after confirmation.
  expect(availableActions({...review,stylist_reviewed_cycle:2},reviewer)).not.toContain("reject_ai");
 });
 it("does not weaken existing manager rejection permission",()=>{
  const manager=actor("manager","production_head",["ai.reject"]);
  const review=task({status:"review",stylist_id:"someone-else"});
  expect(availableActions(review,manager)).toContain("reject_ai");
  expect(availableActions(review,manager)).not.toContain("stylist_review");
 });
 it("only an assigned stylist may finish styling and upload its photos",()=>{
  const taken=task({status:"stylist",workflow_stage_id:"styling.active",stylist_id:"stylist-a"});
  expect(availableActions(taken,stylist)).toContain("finish_stylist");
  expect(availableActions(taken,stylist)).not.toContain("claim_stylist");
  expect(uploadableKinds(taken,stylist)).toContain("stylist_reference");
  expect(availableActions(taken,otherStylist)).not.toContain("finish_stylist");
  expect(availableActions(taken,otherStylist)).not.toContain("claim_stylist");
  expect(uploadableKinds(taken,otherStylist)).not.toContain("stylist_reference");
 });
 it("designers can pick up a dual-approved task from Ready without a status override",()=>{
  const ready=task({status:"ready",designer_id:null,
   category:{route:"design"} as NonNullable<Task["category"]>});
  expect(availableActions(ready,designer)).toContain("claim_design");
  expect(availableActions(ready,designer)).not.toContain("submit_design");
  expect(uploadableKinds(ready,designer)).not.toContain("design");
  expect(planKanbanTransition(ready,"design",designer))
   .toEqual({action:"claim_design",immediate:true});
  expect(availableActions(ready,otherDesigner)).toContain("claim_design");
  const assigned={...ready,designer_id:designer.id};
  expect(availableActions(assigned,designer)).toContain("claim_design");
  expect(availableActions(assigned,otherDesigner)).not.toContain("claim_design");
  const normalReady=task({status:"ready",category:{route:"testing"} as NonNullable<Task["category"]>});
  expect(availableActions(normalReady,designer)).not.toContain("claim_design");
  expect(planKanbanTransition(normalReady,"design",designer)).toBeNull();
 });
 it("unassigned design queue can be claimed but not submitted or uploaded",()=>{
  const queued=task({status:"design",designer_id:null});
  expect(availableActions(queued,designer)).toContain("claim_design");
  expect(availableActions(queued,designer)).not.toContain("submit_design");
  expect(uploadableKinds(queued,designer)).not.toContain("design");
 });
 it("a designer who claimed work may submit, while others cannot",()=>{
  const taken=task({status:"design",designer_id:"designer-a"});
  expect(availableActions(taken,designer)).toContain("submit_design");
  expect(uploadableKinds(taken,designer)).toContain("design");
  expect(availableActions(taken,otherDesigner)).not.toContain("claim_design");
  expect(availableActions(taken,otherDesigner)).not.toContain("submit_design");
  expect(uploadableKinds(taken,otherDesigner)).not.toContain("design");
 });
 it("claim and assignment stay optional permissions in custom roles",()=>{
  const noClaim=actor("stylist-c","stylist",["styling.finish","files.upload_stylist"]);
  expect(availableActions(task({status:"stylist"}),noClaim)).not.toContain("claim_stylist");
  const noAssign=actor("staff","creator",["styling.request"]);
  expect(availableActions(task({status:"in_progress",creator_id:"staff"}),noAssign)).not.toContain("assign");
 });
});
