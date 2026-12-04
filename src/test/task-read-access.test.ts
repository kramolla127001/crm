import {describe,expect,it} from "vitest";
import {filterTasksByReadPermissions,sharedStylistReviewVisible} from "@/lib/task-read-access";
import {applyFilters} from "@/lib/filters";
import type {Profile,Task,TaskStatus} from "@/lib/types";
import type {WorkflowColumnId} from "@/lib/workflow-columns";

const viewer=(id:string,permissions:string[]=[],role="custom",active=true):Profile=>({
 id,role,active,permissions,full_name:id,telegram:null,
} as Profile);
const row=(id:string,status:TaskStatus,patch:Partial<Task>={}):Task=>({
 id,status,number:1,created_by:"initiator",manager_id:"manager-a",
 secondary_manager_id:null,creator_id:null,stylist_id:null,designer_id:null,
 current_cycle:0,stylist_reviewed_cycle:null,ai_approved_at:null,
 category:{route:"testing"},...patch,
} as Task);
const visible=(items:Task[],actor:Profile,columns:WorkflowColumnId[]=[]) =>
 filterTasksByReadPermissions(items,actor,columns).map(x=>x.id);

describe("Column-scoped read access is shared for every active role",()=>{
 it("shows assigned and other employees' creator tasks in the same column",()=>{
  const items=[
   row("self","in_progress",{creator_id:"creator-a"}),
   row("other","in_progress",{creator_id:"creator-b"}),
   row("unassigned","in_progress"),
   row("review","review",{creator_id:"creator-b"}),
  ];
  const creator=viewer("creator-a",[],"creator");
  expect(visible(items,creator,["creator.active"])).toEqual(["self","other","unassigned"]);
  expect(visible(items,viewer("custom-a"),["creator.active"])).toEqual(["self","other","unassigned"]);
  expect(visible(items,creator,["creator.review"])).toEqual(["review"]);
  expect(visible(items,creator,[])).toEqual([]);
 });
 it("does not use assignment to split styling queue and work",()=>{
  const items=[
   row("queue","stylist"),
   row("active-a","stylist",{stylist_id:"stylist-a"}),
   row("active-b","stylist",{stylist_id:"stylist-b"}),
   row("queue-assigned","stylist",{stylist_id:"stylist-a",workflow_stage_id:"styling.queue"}),
  ];
  const stylist=viewer("stylist-a",[],"stylist");
  expect(visible(items,stylist,["styling.queue"])).toEqual(["queue","queue-assigned"]);
  expect(visible(items,stylist,["styling.active"])).toEqual(["active-a","active-b"]);
  expect(visible(items,stylist,["styling.queue","styling.active"])).toEqual(
   ["queue","active-a","active-b","queue-assigned"]);
 });
 it("shares creator review, rework, design review and testing",()=>{
  const items=[
   row("ai-review","review",{creator_id:"different"}),
   row("ai-rework","rework",{creator_id:"different"}),
   row("design-review","design_review",{designer_id:"different"}),
   row("design-rework","design_rework",{designer_id:"different"}),
   row("testing","testing",{manager_id:"different"}),
  ];
  expect(visible(items,viewer("staff"),["creator.review"]))
   .toEqual(["ai-review","ai-rework"]);
  expect(visible(items,viewer("staff"),["design.review"]))
   .toEqual(["design-review","design-rework"]);
  expect(visible(items,viewer("staff"),["testing.active"])).toEqual(["testing"]);
 });
 it("opens every live task within a manager aggregate, including review",()=>{
  const items=[
   row("styling-queue","stylist"),
   row("styling-work","stylist",{stylist_id:"other"}),
   row("creator-work","in_progress",{creator_id:"other"}),
   row("creator-review","review",{creator_id:"other"}),
   row("design-queue","ready",{category:{route:"design"} as NonNullable<Task["category"]>}),
   row("design-work","design",{designer_id:"other"}),
   row("design-review","design_review",{designer_id:"other"}),
   row("testing-queue","ready"),
   row("testing-work","testing",{manager_id:"other"}),
  ];
  const manager=viewer("manager-a",[],"sales_manager");
  expect(visible(items,manager,["manager.styling"])).toEqual(["styling-queue","styling-work"]);
  expect(visible(items,manager,["manager.creator"])).toEqual(["creator-work","creator-review"]);
  expect(visible(items,manager,["manager.design"])).toEqual(
   ["design-queue","design-work","design-review"]);
  expect(visible(items,manager,["manager.testing"])).toEqual(
   ["testing-queue","testing-work"]);
 });
 it("uses only configured global completed/cancelled columns",()=>{
  const items=[row("done","completed"),row("cancelled","cancelled"),row("current","to_do")];
  expect(visible(items,viewer("employee"),["global.completed"])).toEqual(["done"]);
  expect(visible(items,viewer("employee"),["global.cancelled"])).toEqual(["cancelled"]);
  expect(visible(items,viewer("employee"),["intake.todo"])).toEqual(["current"]);
 });
 it("never grants read from old own/all/view-details permissions alone",()=>{
  const items=[
   row("assigned","design",{designer_id:"worker"}),
   row("other","design",{designer_id:"another"}),
  ];
  for(const permissions of [[],["tasks.view_own"],["tasks.view_all"],["tasks.view_details"]]){
   expect(visible(items,viewer("worker",permissions,"designer"))).toEqual([]);
   expect(visible(items,viewer("worker",permissions,"designer"),["design.active"]))
    .toEqual(["assigned","other"]);
  }
 });
 it("rejects inactive users and preserves unrestricted Superuser access",()=>{
  const items=[row("mine","to_do"),row("other","completed")];
  expect(visible(items,viewer("disabled",[],"custom",false),["intake.todo","global.completed"]))
   .toEqual([]);
  expect(visible(items,viewer("root",[],"superuser"))).toEqual(["mine","other"]);
 });
 it("keeps Мои as a voluntary filter while Все shows the entire allowed column",()=>{
  const items=[row("my","in_progress",{creator_id:"worker"}),
   row("another","in_progress",{creator_id:"colleague"})];
  const actor=viewer("worker",[],"creator");
  const allowed=filterTasksByReadPermissions(items,actor,["creator.active"]);
  expect(allowed.map(x=>x.id)).toEqual(["my","another"]);
  expect(applyFilters(allowed,{scope:"mine"},actor.id).map(x=>x.id)).toEqual(["my"]);
  expect(applyFilters(allowed,{scope:"all"},actor.id).map(x=>x.id)).toEqual(["my","another"]);
 });
 it("retains the old shared-stylist-review exception for the Мои filter",()=>{
  const t=row("other","review",{creator_id:"other",stylist_id:"other"});
  expect(sharedStylistReviewVisible(t,viewer("stylist-a",[],"stylist"),["creator.review"])).toBe(true);
  expect(sharedStylistReviewVisible(t,viewer("creator-a",[],"creator"),["creator.review"])).toBe(false);
 });
});
