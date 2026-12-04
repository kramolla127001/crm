import {latestStageVisits, type ActivityStage} from "@/lib/task-activity";
import type {TaskStatus,TaskActivityRecord} from "@/lib/types";

/**
 * UI-only grouping. Actual task.status and audit transitions remain intact,
 * so permissions, uploads and saved history continue using real workflow states.
 */
export function unifiedReviewStatus(status:TaskStatus):TaskStatus {
 if(status==="rework")return "review";
 if(status==="design_rework")return "design_review";
 return status;
}
export const isReworkMode=(status:TaskStatus)=>
 status==="rework"||status==="design_rework";
export const isReviewPhase=(status:TaskStatus)=>
 status==="review"||status==="rework"||status==="design_review"||status==="design_rework";

/** Collapse the two visits to the same review/rework phase into ONE accordion.
 * The newest visit wins, retaining its original ID for stage comments and
 * rejection-reason lookup. Unmodified stages stay untouched.
 */
export function unifiedReviewStages(stages:readonly ActivityStage[]):ActivityStage[] {
 return latestStageVisits(stages.map(stage=>{
  const status=unifiedReviewStatus(stage.status);
  return status===stage.status?stage:{...stage,status};
 }));
}

/** First submission is cycle 1, and every resubmission increments the number.
 * Compute from sanitized audit records rather than trusting AI current_cycle,
 * which can remain zero for older tasks.
 */
export function reviewCycleNumber(
 status:TaskStatus,events:readonly TaskActivityRecord[],
 stage?:Pick<ActivityStage,"started_at">,
 persistedCycle=0,
):number|null {
 const action=status==="review"||status==="rework"?"submit_ai":
  status==="design_review"||status==="design_rework"?"submit_design":null;
 if(!action)return null;
 const end=stage?Date.parse(stage.started_at):Number.POSITIVE_INFINITY;
 const count=events.filter(event=>event.action===action &&
  (!stage || (Number.isFinite(end) && Date.parse(event.created_at)<=end))).length;
 return Math.max(1,count,Number.isFinite(persistedCycle)?persistedCycle:0);
}

/** Hide the redundant first-cycle badge without changing actual review cycles. */
export function displayedReviewCycleNumber(cycle:number|null):number|null {
 return cycle!==null && cycle>1?cycle:null;
}

export function reviewKanbanLabel(status:TaskStatus):string|null {
 if(status==="review")return "Проверка и доработка";
 if(status==="design_review")return "Согласование и доработка дизайна";
 return null;
}
