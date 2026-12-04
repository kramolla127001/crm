import {describe,expect,it} from "vitest";
import {buildTaskActivity,flattenTaskHistory} from "@/lib/task-activity";
import {displayedReviewCycleNumber,isReworkMode,reviewCycleNumber,reviewKanbanLabel,
 unifiedReviewStages,unifiedReviewStatus} from "@/lib/unified-review";
import type {TaskActivityRecord,TaskStatus} from "@/lib/types";

const event=(id:string,action:string,created_at:string,
 before:TaskStatus,after:TaskStatus):TaskActivityRecord=>({
 id,task_id:"task",actor_id:"manager",action,created_at,
 details:{before:{status:before},after:{status:after}},
});

describe("Unified review stages (presentation only)",()=>{
 const initial="2026-11-18T09:00:00Z";
 const creatorEvents=[
  event("1","claim",initial,"to_do","in_progress"),
  event("2","submit_ai","2026-11-18T10:00:00Z","in_progress","review"),
  event("3","reject_ai","2026-11-18T11:00:00Z","review","rework"),
  event("4","asset_version","2026-11-18T12:00:00Z","rework","rework"),
  event("5","submit_ai","2026-11-18T13:00:00Z","rework","review"),
 ];

 it("merges first review and current rework into ONE review accordion",()=>{
  const early=creatorEvents.slice(0,3);
  const raw=buildTaskActivity(early,[],"rework",initial);
  const shown=unifiedReviewStages(raw);
  expect(raw[0]?.status).toBe("rework");
  expect(shown[0]?.status).toBe("review");
  expect(shown[0]?.id).toBe(raw[0]?.id);
  expect(shown.filter(stage=>stage.status==="review")).toHaveLength(1);
  expect(shown.some(stage=>stage.status==="rework")).toBe(false);
  expect(reviewCycleNumber("rework",early,raw[0])).toBe(1);
  expect(displayedReviewCycleNumber(reviewCycleNumber("rework",early,raw[0]))).toBeNull();
  expect(flattenTaskHistory(raw).map(item=>item.entry.id)).toEqual(["1","2","3"]);
  expect(raw[0]?.status).toBe("rework"); // No status/history mutation.
 });

 it("returns to normal reviewing on resubmission with cycle 2 and no old accordion",()=>{
  const raw=buildTaskActivity(creatorEvents,[],"review",initial);
  const shown=unifiedReviewStages(raw);
  expect(shown[0]?.status).toBe("review");
  expect(shown[0]?.id).toBe(raw[0]?.id);
  expect(shown.filter(stage=>stage.status==="review")).toHaveLength(1);
  expect(shown.some(stage=>stage.status==="rework")).toBe(false);
  expect(reviewCycleNumber("review",creatorEvents,raw[0])).toBe(2);
  expect(displayedReviewCycleNumber(reviewCycleNumber("review",creatorEvents,raw[0]))).toBe(2);
  expect(flattenTaskHistory(raw).map(item=>item.entry.id))
   .toEqual(["1","2","3","photo-uploads:4","5"]);
 });

 it("also unifies designer approvals and rework with independent cycles",()=>{
  const rows=[
   event("a","claim_design",initial,"testing","design"),
   event("b","submit_design","2026-11-18T10:00:00Z","design","design_review"),
   event("c","reject_design","2026-11-18T11:00:00Z","design_review","design_rework"),
   event("d","submit_design","2026-11-18T13:00:00Z","design_rework","design_review"),
  ];
  const rework=buildTaskActivity(rows.slice(0,3),[],"design_rework",initial);
  const shown=unifiedReviewStages(rework);
  expect(shown[0]?.status).toBe("design_review");
  expect(shown.filter(s=>s.status==="design_review")).toHaveLength(1);
  expect(reviewCycleNumber("design_rework",rows.slice(0,3),rework[0])).toBe(1);
  expect(displayedReviewCycleNumber(reviewCycleNumber("design_rework",rows.slice(0,3),rework[0]))).toBeNull();
  const second=buildTaskActivity(rows,[],"design_review",initial);
  expect(unifiedReviewStages(second).filter(s=>s.status==="design_review")).toHaveLength(1);
  expect(reviewCycleNumber("design_review",rows,second[0])).toBe(2);
  expect(displayedReviewCycleNumber(reviewCycleNumber("design_review",rows,second[0]))).toBe(2);
 });

 it("only changes display labels; keeps exact database modes distinct",()=>{
  expect(unifiedReviewStatus("rework")).toBe("review");
  expect(unifiedReviewStatus("design_rework")).toBe("design_review");
  expect(unifiedReviewStatus("in_progress")).toBe("in_progress");
  expect(isReworkMode("rework")).toBe(true);
  expect(isReworkMode("design_rework")).toBe(true);
  expect(isReworkMode("review")).toBe(false);
  expect(reviewKanbanLabel("review")).toContain("доработка");
  expect(reviewKanbanLabel("design_review")).toContain("доработка");
  expect(reviewCycleNumber("testing",creatorEvents)).toBeNull();
  expect(reviewCycleNumber("design_review",[],undefined,3)).toBe(3);
 });

 it("does not display the first cycle for either creator or design verification",()=>{
  const firstCreator=reviewCycleNumber("review",creatorEvents,
   {started_at:"2026-11-18T10:00:00Z"});
  const firstDesign=reviewCycleNumber("design_review",[
   event("design-first","submit_design","2026-11-18T10:00:00Z","design","design_review"),
  ]);
  expect(firstCreator).toBe(1);
  expect(firstDesign).toBe(1);
  expect(displayedReviewCycleNumber(firstCreator)).toBeNull();
  expect(displayedReviewCycleNumber(firstDesign)).toBeNull();
  expect(displayedReviewCycleNumber(2)).toBe(2);
  expect(displayedReviewCycleNumber(3)).toBe(3);
  expect(displayedReviewCycleNumber(null)).toBeNull();
 });
 it("counts only submissions from at or before the displayed visit",()=>{
  expect(reviewCycleNumber("review",creatorEvents,
   {started_at:"2026-11-18T10:00:00Z"})).toBe(1);
  expect(reviewCycleNumber("review",creatorEvents,
   {started_at:"2026-11-18T13:00:00Z"})).toBe(2);
 });
});
