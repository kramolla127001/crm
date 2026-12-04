import {buildTaskActivity,type ActivityStage} from "./task-activity";
import {archivePhotos,type ArchivedPhoto} from "./phase-archive-view";
import {frozenArchiveRows} from "./workflow-columns";
import type {PhaseArchiveDetail} from "./api";
import type {TaskActivityRecord,TaskComment,TaskStatus} from "./types";

type ArchiveRow=Record<string,unknown>;
const string=(value:unknown):string=>typeof value==="string"?value:"";
const maybeString=(value:unknown):string|null=>typeof value==="string"?value:null;
const object=(value:unknown):Record<string,unknown>|null=>
 value!==null&&typeof value==="object"&&!Array.isArray(value)
  ?value as Record<string,unknown>:null;
const isStatus=(status:unknown):status is TaskStatus=>
 typeof status==="string"&&[
  "to_do","stylist","in_progress","review","rework","ready","testing",
  "design","design_review","design_rework","completed","cancelled",
 ].includes(status);

/** All visits that existed at capture time, never the live task's later visits.
 * The terminal handoff event is retained on the completed stage, but the
 * newly-entered, empty destination stage is NOT part of the frozen history.
 */
export function archiveTimelineStages(detail:PhaseArchiveDetail):ActivityStage[] {
 const task=detail.task_snapshot;
 const captured=detail.captured_at;
 const rows=frozenArchiveRows(
  detail.event_snapshot?.events,captured,detail.event_cutoff_id);
 const events:TaskActivityRecord[]=rows.filter(row=>!!string(row["created_at"])&&!!string(row["action"]))
  .map(row=>({
   id:String(row["id"]??""),
   task_id:detail.task_id,
   actor_id:maybeString(row["actor_id"]),
   action:string(row["action"]),
   details:object(row["details"]),
   created_at:string(row["created_at"]),
  }));
 const comments:TaskComment[]=frozenArchiveRows(
  detail.event_snapshot?.comments,captured)
  .filter(row=>!!string(row["created_at"]))
  .map(row=>({
   id:String(row["id"]??""),
   task_id:detail.task_id,
   author_id:maybeString(row["author_id"]),
   body:string(row["body"]),
   created_at:string(row["created_at"]),
  }));
 const archivedStatus=isStatus(task["archive_status"])
  ?task["archive_status"] as TaskStatus:null;
 const finalStatus=isStatus(task["status"])?task["status"] as TaskStatus:
  archivedStatus??"to_do";
 const created=string(task["created_at"])||captured;
 const stages=buildTaskActivity(events,comments,finalStatus,created);
 // The completed department's snapshot was taken as its transition finished:
 // its terminal event often enters the NEXT department at exactly captured_at.
 // Do not show that empty next department as if work had occurred there.
 if(archivedStatus&&stages[0]?.status!==archivedStatus &&
    stages[0]?.entries.length===0){
  stages.shift();
 }
 const capturedStages=stages.filter(stage=>Date.parse(stage.started_at)<=Date.parse(captured));
 // Older snapshot data may have incomplete before/after status payloads.
 // Keep the completed status represented instead of marking a prior stage Done.
 if(archivedStatus&&capturedStages[0]?.status!==archivedStatus){
  capturedStages.unshift({
   id:"archive-completed:"+detail.run_id,
   status:archivedStatus,started_at:captured,entries:[],
  });
 }
 return capturedStages;
}

/** Classify captured versions into the visit when they were uploaded. This
 * prevents the last department's photo gallery from swallowing earlier stages.
 * Completed review visits also show the complete submitted set, like the
 * regular task modal, but only from the capture (not the live task).
 */
export function archivePhotosForStage(
 stages:readonly ActivityStage[],stage:ActivityStage,detail:PhaseArchiveDetail,
):ArchivedPhoto[] {
 const photos=archivePhotos(detail);
 const started=Date.parse(stage.started_at);
 const later=stages
  .filter(other=>other.id!==stage.id&&Date.parse(other.started_at)>started)
  .map(other=>Date.parse(other.started_at));
 const ended=later.length?Math.min(...later):Date.parse(detail.captured_at)+1;
 const producerStatuses:Record<string,readonly TaskStatus[]>={
  manager_reference:["to_do","stylist"],
  stylist_reference:["stylist"],
  ai:["in_progress","rework","review"],
  design:["design","design_rework","design_review"],
  test_screenshot:["testing"],
 };
 const bounds=(visit:ActivityStage)=>{
  const first=Date.parse(visit.started_at);
  const next=stages.filter(other=>other.id!==visit.id&&Date.parse(other.started_at)>first)
   .map(other=>Date.parse(other.started_at));
  return {first,end:next.length?Math.min(...next):Date.parse(detail.captured_at)+1};
 };
 return photos.filter(photo=>{
  const at=photo.created_at?Date.parse(photo.created_at):NaN;
  const allowed=producerStatuses[photo.kind];
  const eligible=allowed?stages.filter(visit=>allowed.includes(visit.status)):[];
  const choices=eligible.length?eligible:stages;
  const matching=choices.find(visit=>{
   const window=bounds(visit);
   return Number.isFinite(at)&&at>=window.first&&at<window.end;
  });
  // Old archive rows may predate their first recorded activity event. In
  // that case choose the earliest matching material stage, not an unrelated
  // preceding department. All stages are newest-first.
  const oldest=choices[choices.length-1];
  const latest=choices[0];
  const target=matching??(Number.isFinite(at)&&oldest&&at<Date.parse(oldest.started_at)
   ?oldest:latest);
  if(target?.id===stage.id)return true;
  // Approval/review shows the full submitted set as of this captured review,
  // including photos added in earlier creator/design work visits.
  return (stage.status==="review"&&photo.kind==="ai"||
          stage.status==="design_review"&&photo.kind==="design")&&
   Number.isFinite(at)&&at<ended;
 });
}

export function archiveStageCommentsForStage(
 stages:readonly ActivityStage[],stage:ActivityStage,detail:PhaseArchiveDetail,
):ArchiveRow[] {
 const started=Date.parse(stage.started_at);
 const later=stages
  .filter(other=>other.id!==stage.id&&Date.parse(other.started_at)>started)
  .map(other=>Date.parse(other.started_at));
 const ended=later.length?Math.min(...later):Date.parse(detail.captured_at)+1;
 const earliest=stages.every(other=>Date.parse(other.started_at)>=started);
 return frozenArchiveRows(detail.event_snapshot?.stage_comments,detail.captured_at)
  .filter(comment=>{
   const time=Date.parse(string(comment["created_at"]));
   return Number.isFinite(time)&&time<ended&&(time>=started||earliest);
  });
}
