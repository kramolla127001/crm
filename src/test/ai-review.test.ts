import { describe, expect, it } from "vitest";
import { aiApprovalFields, aiRejectionFields, aiRejectionPayload, needsStylistBypassReason, needsStylistBypassForStatusChange, shouldApproveAiDirectly,
 stylistVerifiedCurrentCycle } from "@/lib/ai-review";
import type { Task } from "@/lib/types";

type ReviewTask=Pick<Task,"status"|"current_cycle"|"stylist_reviewed_cycle">;
const task=(reviewed:number|null,cycle=4):ReviewTask=>({
 status:"review",current_cycle:cycle,stylist_reviewed_cycle:reviewed,
});

describe("Stylist verification is a separate step per AI review cycle",()=>{
 it("requires explicit confirmation in the current cycle, not an earlier one",()=>{
  expect(stylistVerifiedCurrentCycle(task(4))).toBe(true);
  expect(stylistVerifiedCurrentCycle(task(null))).toBe(false);
  expect(stylistVerifiedCurrentCycle(task(3))).toBe(false);
  expect(stylistVerifiedCurrentCycle(task(4,5))).toBe(false);
  expect(stylistVerifiedCurrentCycle(task(0,0))).toBe(true);
 });
 it("approves with one click even if the stylist has not checked this cycle",()=>{
  for(const unreviewed of [task(null),task(3)]) {
   // A manual status override still has its own bypass requirement.
   expect(needsStylistBypassReason(unreviewed)).toBe(true);
   expect(aiApprovalFields(unreviewed)).toEqual([]);
   expect(shouldApproveAiDirectly(unreviewed)).toBe(true);
  }
 });
 it("requires only a rework reason when rejecting creator photos, regardless of stylist review",()=>{
  const fields=aiRejectionFields();
  expect(fields.map(f=>f.name)).toEqual(["reason"]);
  expect(fields[0]).toEqual(expect.objectContaining({
   name:"reason",label:"Причина доработки",required:true,
  }));
  // Manager approval no longer has a separate confirmation form.
  expect(aiApprovalFields(task(null))).toEqual([]);
  expect(aiApprovalFields(task(4))).toEqual([]);
 });
 it("sends the authored rework explanation without a stylist-bypass field",()=>{
  const payload=aiRejectionPayload(["slot-1","slot-2"],"  Недостаточный контраст  ");
  expect(payload).toEqual({
   slot_ids:["slot-1","slot-2"],reason:"Недостаточный контраст",
  });
  expect(payload).not.toHaveProperty("bypass_reason");
  expect(payload).not.toHaveProperty("comment");
 });

 it("approves directly in Review whether or not the stylist checked",()=>{
  expect(shouldApproveAiDirectly(task(4))).toBe(true);
  expect(aiApprovalFields(task(4))).toEqual([]);
  expect(needsStylistBypassReason({...task(null),status:"rework"})).toBe(false);
  expect(shouldApproveAiDirectly({...task(4),status:"rework"})).toBe(false);
 });
 it("the override requires a reason for Ready or Rework even from another status",()=>{
  const unverified={...task(null),status:"in_progress" as const};
  expect(needsStylistBypassForStatusChange(unverified,"ready")).toBe(true);
  expect(needsStylistBypassForStatusChange(unverified,"rework")).toBe(true);
  expect(needsStylistBypassForStatusChange(unverified,"stylist")).toBe(false);
  expect(needsStylistBypassForStatusChange(task(null),"to_do")).toBe(true);
  expect(needsStylistBypassForStatusChange(task(4),"ready")).toBe(false);
 });

 it("prior stylist work is not required to approve directly",()=>{
  const afterStylistStage={...task(null),stylist_stage_passed:true};
  expect(shouldApproveAiDirectly(afterStylistStage)).toBe(true);
  expect(aiApprovalFields(afterStylistStage)).toEqual([]);
 });
});
