import {describe,expect,it} from "vitest";
import {availableActions,needsMyAction} from "@/lib/permissions";
import {availableReworkSelection} from "@/lib/rework-selection";
import type {Profile,Task} from "@/lib/types";

const actor=(id:string,role:string,permissions:string[]):Profile=>({
 id,role,permissions,active:true,full_name:role,telegram:null,
});
const stylist=actor("stylist-1","stylist",["styling.review","styling.claim_review"]);
const head=actor("manager-1","production_head",["ai.approve","ai.reject","workflow.override"]);
const superuser=actor("admin","superuser",["*"]);
const task=(patch:Partial<Task>={}):Task=>({
 id:"task-ai",number:22,status:"review",created_by:"manager-1",
 creator_id:"creator-1",stylist_id:"stylist-1",designer_id:null,
 current_cycle:2,stylist_reviewed_cycle:null,
 ...patch,
} as Task);

describe("Permission-based AI review actions",()=>{
 it("assigned stylist confirms photos without a rework action",()=>{
  const actions=availableActions(task(),stylist);
  expect(actions).toContain("stylist_review");
  expect(actions).not.toContain("approve_ai");
  expect(actions).not.toContain("reject_ai");
  expect(availableReworkSelection("review",actions)).toBeNull();
 });
 it("stylist cannot reject even with an accidental ai.reject grant",()=>{
  const elevated=actor(stylist.id,"stylist",["styling.review","ai.reject"]);
  expect(availableActions(task(),elevated)).toContain("stylist_review");
  expect(availableActions(task(),elevated)).not.toContain("reject_ai");
 });
 it("production head approves or rejects selected photos without stylist confirmation",()=>{
  const actions=availableActions(task(),head);
  expect(actions).toContain("approve_ai");
  expect(actions).toContain("reject_ai");
  expect(actions).not.toContain("stylist_review");
  expect(availableReworkSelection("review",actions)).toBe("reject_ai");
 });
 it("superuser may approve or reject but cannot impersonate the assigned stylist",()=>{
  const actions=availableActions(task(),superuser);
  expect(actions).not.toContain("stylist_review");
  expect(actions).toContain("approve_ai");
  expect(actions).toContain("reject_ai");
 });
 it("confirmed stylist work no longer counts as requiring an action",()=>{
  expect(needsMyAction(task(),stylist)).toBe(true);
  expect(needsMyAction(task({stylist_reviewed_cycle:2}),stylist)).toBe(false);
  expect(needsMyAction(task({stylist_reviewed_cycle:1}),stylist)).toBe(true);
  expect(needsMyAction(task({stylist_reviewed_cycle:2}),head)).toBe(true);
 });
 it("requires an explicit claim before a free review conclusion",()=>{
  const free=task({stylist_id:null});
  const actions=availableActions(free,stylist);
  expect(actions).toContain("claim_stylist");
  expect(actions).not.toContain("stylist_review");
  expect(needsMyAction(free,stylist)).toBe(true);
  expect(availableActions(task({stylist_id:stylist.id}),stylist)).toContain("stylist_review");
 });
 it("prevents taking over a review already assigned to another stylist",()=>{
  const other=actor("stylist-2","stylist",["styling.review","styling.claim_review"]);
  expect(availableActions(task(),other)).not.toContain("claim_stylist");
  expect(availableActions(task(),other)).not.toContain("stylist_review");
  expect(availableActions(task({stylist_id:null}),other)).toContain("claim_stylist");
  expect(availableActions(task({stylist_id:null,stylist_reviewed_cycle:2}),other))
   .not.toContain("claim_stylist");
 });
 it("does not allow non-stylist staff to seize an occupied stylist review",()=>{
  expect(availableActions(task(),superuser)).not.toContain("claim_stylist");
  const custom=actor("custom-1","custom_style_role",["styling.review","styling.claim_review"]);
  expect(availableActions(task(),custom)).not.toContain("claim_stylist");
  expect(availableActions(task({stylist_id:null}),custom)).toContain("claim_stylist");
 });
 it("denies a workflow override that would impersonate the stylist",()=>{
  const headWithReview=actor("head","production_head",["styling.review","workflow.override"]);
  expect(availableActions(task(),headWithReview)).not.toContain("stylist_review");
 });
 it("a custom reviewer must claim the task before photo rejection or approval",()=>{
  const custom=actor("custom-1","custom_style_role",["styling.review","styling.claim_review"]);
  const actions=availableActions(task({stylist_id:null}),custom);
  expect(actions).toContain("claim_stylist");
  expect(actions).not.toContain("stylist_review");
  expect(availableReworkSelection("review",actions)).toBeNull();
  const assigned=availableActions(task({stylist_id:custom.id}),custom);
  expect(assigned).not.toContain("reject_ai");
  expect(assigned).toContain("stylist_review");
 });
 it("does not let a production head claim review using ordinary styling permissions",()=>{
  const headWithBoth=actor("head","production_head",["styling.claim","styling.review","workflow.override"]);
  expect(availableActions(task({stylist_id:null}),headWithBoth)).not.toContain("claim_stylist");
 });
 it("resets stylist confirmation per cycle without enabling rework",()=>{
  expect(availableActions(task({stylist_reviewed_cycle:2}),stylist)).not.toContain("stylist_review");
  expect(availableActions(task({stylist_reviewed_cycle:2}),stylist)).not.toContain("reject_ai");
  expect(availableActions(task({stylist_reviewed_cycle:1}),stylist)).toContain("stylist_review");
  expect(availableActions(task({stylist_reviewed_cycle:1}),stylist)).not.toContain("reject_ai");
 });
});
