import {describe,expect,it} from "vitest";
import {
 archiveTimelineStages,archivePhotosForStage,archiveStageCommentsForStage,
} from "@/lib/phase-archive-history";
import {latestStageVisits} from "@/lib/task-activity";
import type {PhaseArchiveDetail} from "@/lib/api";

const capture="2026-11-29T19:12:00Z";
const frozen:PhaseArchiveDetail={
 run_id:"run-styling",task_id:"task-1",phase:"styling",iteration:1,
 assignee_id:"stylist-1",captured_at:capture,completed_at:capture,event_cutoff_id:4,
 task_snapshot:{
  id:"task-1",created_at:"2026-11-29T18:00:00Z",
  status:"in_progress",archive_status:"stylist",
 },
 file_versions:[
  {version_id:"manager",kind:"manager_reference",path:"task/manager.jpg",
   filename:"manager.jpg",version_number:1,created_at:"2026-11-29T18:15:00Z"},
  {version_id:"stylist",kind:"stylist_reference",path:"task/stylist.jpg",
   filename:"stylist.jpg",version_number:1,created_at:"2026-11-29T19:09:00Z"},
  {version_id:"future",kind:"ai",path:"task/future.jpg",
   filename:"future.jpg",version_number:1,created_at:"2026-11-29T20:00:00Z"},
 ],
 event_snapshot:{
  events:[
   {id:1,action:"create",actor_id:"manager-1",created_at:"2026-11-29T18:00:00Z"},
   {id:2,action:"route_styling",actor_id:"manager-1",
    created_at:"2026-11-29T18:34:00Z",
    details:{before:{status:"to_do"},after:{status:"stylist"}}},
   {id:3,action:"asset_version",actor_id:"stylist-1",created_at:"2026-11-29T19:09:00Z"},
   {id:4,action:"finish_stylist",actor_id:"stylist-1",created_at:capture,
    details:{before:{status:"stylist"},after:{status:"in_progress"}}},
   {id:5,action:"submit_ai",created_at:"2026-11-29T20:00:00Z",
    details:{before:{status:"in_progress"},after:{status:"review"}}},
  ],
  comments:[
   {id:"task-comment",author_id:"manager-1",body:"Ранний комментарий",
    created_at:"2026-11-29T18:25:00Z"},
  ],
  stage_comments:[
   {id:"manager-comment",body:"Комментарии менеджера",created_at:"2026-11-29T18:25:00Z"},
   {id:"stylist-comment",body:"Комментарии стилиста",created_at:"2026-11-29T19:05:00Z"},
   {id:"future-comment",body:"После снимка",created_at:"2026-11-29T20:00:00Z"},
  ],
 },
};

describe("Frozen Done snapshots reproduce complete history to capture",()=>{
 it("shows every captured status, but not the next empty department",()=>{
  const stages=archiveTimelineStages(frozen);
  expect(stages.map(stage=>stage.status)).toEqual(["stylist","to_do"]);
  expect(stages[0]?.entries.map(item=>item.action)).toContain("finish_stylist");
  expect(stages.some(stage=>stage.status==="in_progress")).toBe(false);
  expect(stages.flatMap(stage=>stage.entries).some(e=>e.action==="submit_ai")).toBe(false);
  expect(stages.flatMap(stage=>stage.entries).some(e=>e.action==="comment")).toBe(true);
 });
 it("keeps captured images in their respective earlier stage",()=>{
  const stages=archiveTimelineStages(frozen);
  const stylist=stages.find(stage=>stage.status==="stylist")!;
  const todo=stages.find(stage=>stage.status==="to_do")!;
  expect(archivePhotosForStage(stages,todo,frozen).map(item=>item.filename))
   .toEqual(["manager.jpg"]);
  expect(archivePhotosForStage(stages,stylist,frozen).map(item=>item.filename))
   .toEqual(["stylist.jpg"]);
  expect(stages.flatMap(stage=>archivePhotosForStage(stages,stage,frozen))
   .some(photo=>photo.filename==="future.jpg")).toBe(false);
 });
 it("scopes stage discussions by historical time, excluding subsequent changes",()=>{
  const stages=archiveTimelineStages(frozen);
  const stylist=stages.find(stage=>stage.status==="stylist")!;
  const todo=stages.find(stage=>stage.status==="to_do")!;
  expect(archiveStageCommentsForStage(stages,todo,frozen).map(c=>c["body"]))
   .toEqual(["Комментарии менеджера"]);
  expect(archiveStageCommentsForStage(stages,stylist,frozen).map(c=>c["body"]))
   .toEqual(["Комментарии стилиста"]);
 });
 it("does not show a future stage when events are filtered by permissions",()=>{
  const restricted:PhaseArchiveDetail={...frozen,event_snapshot:{
   events:[],comments:[],stage_comments:[],
  }};
  const stages=archiveTimelineStages(restricted);
  expect(stages.map(stage=>stage.status)).toEqual(["stylist"]);
  expect(stages[0]?.entries).toEqual([]);
 });
 it("removes duplicate review and work stage tiles without losing visits in audit history",()=>{
  const detail:PhaseArchiveDetail={...frozen,phase:"creator",captured_at:"2026-11-29T20:15:00Z",
   event_cutoff_id:9,task_snapshot:{...frozen.task_snapshot,status:"ready",archive_status:"review"},
   event_snapshot:{...frozen.event_snapshot,events:[
    ...frozen.event_snapshot.events.slice(0,4),
    {id:5,action:"submit_ai",created_at:"2026-11-29T19:20:00Z",
     details:{before:{status:"in_progress"},after:{status:"review"}}},
    {id:6,action:"reject_ai",created_at:"2026-11-29T19:30:00Z",
     details:{before:{status:"review"},after:{status:"rework"}}},
    {id:7,action:"asset_version",created_at:"2026-11-29T19:40:00Z"},
    {id:8,action:"submit_ai",created_at:"2026-11-29T19:50:00Z",
     details:{before:{status:"rework"},after:{status:"review"}}},
    {id:9,action:"approve_ai",created_at:"2026-11-29T20:15:00Z",
     details:{before:{status:"review"},after:{status:"ready"}}},
   ]}};
  const all=archiveTimelineStages(detail),visible=latestStageVisits(all);
  expect(all.filter(stage=>stage.status==="review")).toHaveLength(2);
  expect(visible.map(stage=>stage.status)).toEqual(
   ["review","rework","in_progress","stylist","to_do"]);
  expect(all.flatMap(stage=>stage.entries).filter(entry=>entry.action==="submit_ai"))
   .toHaveLength(2);
 });
 it("includes the full creator history through review, but not its next stage",()=>{
  const creator:PhaseArchiveDetail={
   ...frozen,phase:"creator",captured_at:"2026-11-29T20:00:00Z",task_snapshot:{
    ...frozen.task_snapshot,status:"ready",archive_status:"review",
   },
   event_cutoff_id:7,
   event_snapshot:{
    ...frozen.event_snapshot,events:[
     ...frozen.event_snapshot.events.slice(0,4),
     {id:5,action:"submit_ai",created_at:"2026-11-29T19:20:00Z",
      details:{before:{status:"in_progress"},after:{status:"review"}}},
     {id:6,action:"stylist_review",created_at:"2026-11-29T19:30:00Z"},
     // Approval occurs at this archive capture, after the review events.
     {id:7,action:"approve_ai",created_at:"2026-11-29T20:00:00Z",
      details:{before:{status:"review"},after:{status:"ready"}}},
    ],
   },
  };
  const stages=archiveTimelineStages(creator);
  expect(stages[0]?.status).toBe("review");
  expect(stages.map(stage=>stage.status)).toEqual(["review","in_progress","stylist","to_do"]);
  expect(stages.every(stage=>stage.status!=="ready")).toBe(true);
 });
});
