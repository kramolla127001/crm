import { describe, expect, it } from "vitest";
import { latestStageVisits, flattenTaskHistory } from "@/lib/task-activity";
import { stageMaterialSlots } from "@/lib/stage-materials";
import type { ActivityStage, ActivityEntry } from "@/lib/task-activity";
import type { AssetSlot, AssetVersion } from "@/lib/types";

const version=(id:string,number:number,at:string):AssetVersion=>({
 id,slot_id:"photo",version_number:number,created_at:at,storage_path:id,
 filename:id+".png",mime_type:"image/png",created_by:"worker",
});
const oldPhoto=version("v1",1,"2026-11-18T10:30:00Z");
const newPhoto=version("v2",2,"2026-11-18T14:30:00Z");
const slot:AssetSlot={
 id:"photo",task_id:"task",kind:"ai",slot_number:1,review_state:"pending",
 current_version_id:"v2",current:newPhoto,created_at:oldPhoto.created_at,
 versions:[oldPhoto,newPhoto],
};
const event=(id:string,at:string):ActivityEntry=>({
 id,actor_id:"worker",action:"asset_version",created_at:at,
 source:"event",status:"in_progress",details:{slot_id:"photo"},
});
const stages:ActivityStage[]=[
 {id:"new-work",status:"in_progress",started_at:"2026-11-18T14:00:00Z",
  entries:[event("upload2",newPhoto.created_at)]},
 {id:"review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
 {id:"old-work",status:"in_progress",started_at:"2026-11-18T10:00:00Z",
  entries:[event("upload1",oldPhoto.created_at)]},
 {id:"todo",status:"to_do",started_at:"2026-11-18T09:00:00Z",entries:[]},
];
describe("Last workflow visit media",()=>{
 it("keeps only the last visit of a repeated status on the card",()=>{
  expect(latestStageVisits(stages).map(s=>s.id)).toEqual(["new-work","review","todo"]);
  expect(stageMaterialSlots(stages,stages[0]!,[slot],"ai")[0]?.current?.id).toBe("v2");
 });
 it("never imports older work-visit photos into a newer work visit",()=>{
  const olderOnly={...slot,current:oldPhoto,current_version_id:"v1",versions:[oldPhoto]};
  expect(stageMaterialSlots(stages,stages[0]!,[olderOnly],"ai")).toEqual([]);
 });
 it("reconstructs historical work and review snapshots, never showing future versions",()=>{
  const prior=stageMaterialSlots(stages,stages[2]!,[slot],"ai");
  expect(prior.map(s=>s.current?.id)).toEqual(["v1"]);
  expect(prior[0]?.versions.map(v=>v.id)).toEqual(["v1"]);
  const review=stageMaterialSlots(stages,stages[1]!,[slot],"ai");
  expect(review.map(s=>s.current?.id)).toEqual(["v1"]);
 });
 it("keeps old versions inside review badge menus without showing them as tiles",()=>{
  const future=version("v3",3,"2026-11-18T18:30:00Z");
  const all:AssetSlot={...slot,current:future,current_version_id:future.id,
   versions:[oldPhoto,newPhoto,future]};
  const timeline:ActivityStage[]=[
   {id:"future-work",status:"in_progress",started_at:"2026-11-18T18:00:00Z",entries:[]},
   {id:"review",status:"review",started_at:"2026-11-18T15:00:00Z",entries:[]},
   {id:"work",status:"rework",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"old-review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"old-work",status:"in_progress",started_at:"2026-11-18T10:00:00Z",entries:[]},
  ];
  const review=stageMaterialSlots(timeline,timeline[1]!,[all],"ai");
  expect(review).toHaveLength(1);
  expect(review[0]?.current?.id).toBe("v2");
  expect(review[0]?.versions.map(v=>v.id)).toEqual(["v2","v1"]);
  expect(stageMaterialSlots(timeline,timeline[2]!,[all],"ai")[0]?.versions.map(v=>v.id))
   .toEqual(["v2","v1"]);
  const earlier=stageMaterialSlots(timeline,timeline[3]!,[all],"ai");
  expect(earlier[0]?.versions.map(v=>v.id)).toEqual(["v1"]);
 });
 it("honors a previous version deliberately reselected for the active rework",()=>{
  const reverted:AssetSlot={...slot,current:oldPhoto,current_version_id:oldPhoto.id};
  const timeline:ActivityStage[]=[
   {id:"active",status:"rework",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"work",status:"in_progress",started_at:"2026-11-18T10:00:00Z",entries:[]},
  ];
  const shown=stageMaterialSlots(timeline,timeline[0]!,[reverted],"ai");
  expect(shown[0]?.current?.id).toBe("v1");
  expect(shown[0]?.versions.map(v=>v.id)).toEqual(["v2","v1"]);
 });
 it("offers both saved versions in the active designer rework menu",()=>{
  const design:AssetSlot={...slot,kind:"design"};
  const timeline:ActivityStage[]=[
   {id:"design-rework",status:"design_rework",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"review",status:"design_review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"design-work",status:"design",started_at:"2026-11-18T10:00:00Z",entries:[]},
  ];
  const slots=stageMaterialSlots(timeline,timeline[0]!,[design],"design");
  expect(slots).toHaveLength(1);
  expect(slots[0]?.current?.id).toBe("v2");
  expect(slots[0]?.versions.map(version=>version.id)).toEqual(["v2","v1"]);
 });
 it("provides design version history only during design approval",()=>{
  const design:AssetSlot={...slot,kind:"design"};
  const timeline:ActivityStage[]=[
   {id:"design-review",status:"design_review",started_at:"2026-11-18T16:00:00Z",entries:[]},
   {id:"design",status:"design",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"design-rework",status:"design_rework",started_at:"2026-11-18T10:00:00Z",entries:[]},
  ];
  const reviewer=stageMaterialSlots(timeline,timeline[0]!,[design],"design");
  expect(reviewer[0]?.current?.id).toBe("v2");
  expect(reviewer[0]?.versions.map(v=>v.id)).toEqual(["v2","v1"]);
  const producer=stageMaterialSlots(timeline,timeline[1]!,[design],"design");
  expect(producer[0]?.versions.map(v=>v.id)).toEqual(["v2"]);
 });
 it("does not show unregistered or deleted slots as current photo tiles",()=>{
  const blank={...slot,current:null,current_version_id:null,versions:[]};
  expect(stageMaterialSlots(stages,stages[0]!,[blank],"ai")).toEqual([]);
  const orphan={...blank,versions:[oldPhoto,newPhoto]};
  expect(stageMaterialSlots(stages,stages[0]!,[orphan],"ai")).toEqual([]);
  expect(stageMaterialSlots(stages,stages[2]!,[orphan],"ai")).toEqual([]);
  // Removed versions remain accessible through their own historical upload events.
  expect(flattenTaskHistory(stages).flatMap(s=>s.entry.groupedUploads?.map(u=>u.id)??[]).sort())
   .toEqual(["upload1","upload2"]);
 });
 it("shows earlier stylist photos during creator work without leaking later uploads",()=>{
  const stylistOld=version("stylist-old",1,"2026-11-18T10:20:00Z");
  const stylistFuture=version("stylist-future",1,"2026-11-18T14:20:00Z");
  const first:AssetSlot={
   ...slot,id:"stylist-one",kind:"stylist_reference",
   current:stylistOld,current_version_id:stylistOld.id,versions:[stylistOld],
  };
  const later:AssetSlot={
   ...slot,id:"stylist-two",kind:"stylist_reference",
   current:stylistFuture,current_version_id:stylistFuture.id,versions:[stylistFuture],
  };
  const visits:ActivityStage[]=[
   {id:"new-work",status:"in_progress",started_at:"2026-11-18T15:00:00Z",entries:[]},
   {id:"new-stylist",status:"stylist",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"old-work",status:"in_progress",started_at:"2026-11-18T11:00:00Z",entries:[]},
   {id:"old-stylist",status:"stylist",started_at:"2026-11-18T10:00:00Z",entries:[]},
   {id:"to-do",status:"to_do",started_at:"2026-11-18T09:00:00Z",entries:[]},
  ];
  const photos=[first,later];
  expect(stageMaterialSlots(visits,visits[3]!,photos,"stylist_reference")
   .map(s=>s.current?.id)).toEqual(["stylist-old"]);
  expect(stageMaterialSlots(visits,visits[0]!,photos,"stylist_reference")
   .map(s=>s.current?.id)).toEqual(["stylist-old","stylist-future"]);
  expect(stageMaterialSlots(visits,visits[5]!,photos,"stylist_reference")).toEqual([]);
  // At the first review only photos uploaded before that review are visible.
  expect(stageMaterialSlots(visits,visits[2]!,photos,"stylist_reference")
   .map(s=>s.current?.id)).toEqual(["stylist-old"]);
  // Future and removed materials must never reappear in historical work.
  expect(stageMaterialSlots(visits,visits[0]!,[
   {...first,current:null,current_version_id:null},later,
  ],"stylist_reference").map(s=>s.id)).toEqual(["stylist-two"]);
 });
 it("shows stylist references in current review and rework as read-only source materials",()=>{
  const old=version("stylist-early",1,"2026-11-18T11:00:00Z");
  const future=version("stylist-future",2,"2026-11-18T18:00:00Z");
  const active:AssetSlot={...slot,id:"stylist-photo",kind:"stylist_reference",
   current:future,current_version_id:future.id,versions:[old,future]};
  const visits:ActivityStage[]=[
   {id:"future-stylist",status:"stylist",started_at:"2026-11-18T17:00:00Z",entries:[]},
   {id:"rework",status:"rework",started_at:"2026-11-18T16:00:00Z",entries:[]},
   {id:"review",status:"review",started_at:"2026-11-18T15:00:00Z",entries:[]},
   {id:"creator",status:"in_progress",started_at:"2026-11-18T13:00:00Z",entries:[]},
   {id:"stylist",status:"stylist",started_at:"2026-11-18T10:00:00Z",entries:[]},
   {id:"todo",status:"to_do",started_at:"2026-11-18T09:00:00Z",entries:[]},
  ];
  for(const stage of [visits[1]!,visits[2]!]){
   const references=stageMaterialSlots(visits,stage,[active],"stylist_reference");
   expect(references).toHaveLength(1);
   expect(references[0]?.current?.id).toBe("stylist-early");
   expect(references[0]?.versions.map(v=>v.id)).toEqual(["stylist-early"]);
  }
  // Creator work keeps the preceding stylist photos; To Do never imports them.
  expect(stageMaterialSlots(visits,visits[3]!,[active],"stylist_reference")
   .map(s=>s.current?.id)).toEqual(["stylist-early"]);
  expect(stageMaterialSlots(visits,visits[5]!,[active],"stylist_reference")).toEqual([]);
  expect(stageMaterialSlots(visits,visits[2]!,[
   {...active,current:null,current_version_id:null},
  ],"stylist_reference")).toEqual([]);
 });
 it("carries manager references forward while isolating other photo groups to their own visit",()=>{
  const oldManagerVersion={
   ...oldPhoto,id:"manager-v1",slot_id:"manager",filename:"reference.png",
  };
  const manager:AssetSlot={
   ...slot,id:"manager",kind:"manager_reference",current_version_id:"manager-v1",
   current:oldManagerVersion,versions:[oldManagerVersion],
  };
  const previousAi:AssetSlot={
   ...slot,id:"previous-ai",current:oldPhoto,current_version_id:"v1",
   versions:[oldPhoto],
  };
  const freshAi:AssetSlot={
   ...slot,id:"fresh-ai",current:newPhoto,current_version_id:"v2",
   versions:[newPhoto],
  };
  expect(stageMaterialSlots(stages,stages[0]!,[manager,previousAi,freshAi],"manager_reference")
   .map(photo=>photo.current?.id)).toEqual(["manager-v1"]);
  expect(stageMaterialSlots(stages,stages[0]!,[manager,previousAi,freshAi],"ai")
   .map(photo=>photo.id)).toEqual(["fresh-ai"]);
  expect(stageMaterialSlots(stages,stages[0]!,[slot],"ai")[0]?.versions.map(v=>v.id))
   .toEqual(["v2"]);
 });
 it("carries manager references forward except on ready and closed stages",()=>{
  const reference=version("manager-photo",1,"2026-11-18T09:30:00Z");
  const manager:AssetSlot={
   ...slot,id:"manager",kind:"manager_reference",current:reference,
   current_version_id:reference.id,versions:[reference],
  };
  const visits:ActivityStage[]=[
   {id:"completed",status:"completed",started_at:"2026-11-18T20:00:00Z",entries:[]},
   {id:"design-review",status:"design_review",started_at:"2026-11-18T18:00:00Z",entries:[]},
   {id:"design",status:"design",started_at:"2026-11-18T17:00:00Z",entries:[]},
   {id:"testing",status:"testing",started_at:"2026-11-18T16:00:00Z",entries:[]},
   {id:"ready",status:"ready",started_at:"2026-11-18T15:00:00Z",entries:[]},
   {id:"rework",status:"rework",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"review",status:"review",started_at:"2026-11-18T13:00:00Z",entries:[]},
   {id:"work",status:"in_progress",started_at:"2026-11-18T11:00:00Z",entries:[]},
   {id:"todo",status:"to_do",started_at:"2026-11-18T09:00:00Z",entries:[]},
  ];
  for(const stage of visits){
   const shown=stageMaterialSlots(visits,stage,[manager],"manager_reference");
   if(stage.status==="ready" || stage.status==="completed" || stage.status==="cancelled"){
    expect(shown,stage.status).toEqual([]);
   }else{
    expect(shown.map(photo=>photo.id),stage.status).toEqual(["manager"]);
    expect(shown[0]?.versions.map(v=>v.id)).toEqual([reference.id]);
   }
  }
  const cancelled:ActivityStage={id:"cancelled",status:"cancelled",started_at:"2026-11-18T21:00:00Z",entries:[]};
  expect(stageMaterialSlots([cancelled,...visits],cancelled,[manager],"manager_reference")).toEqual([]);
  // Reference uploaded after the old To Do visit must NOT appear retrospectively.
  const uploadedLater={...reference,id:"late-reference",created_at:"2026-11-18T12:00:00Z"};
  const lateSlot={...manager,current:uploadedLater,current_version_id:uploadedLater.id,
   versions:[uploadedLater]};
  expect(stageMaterialSlots(visits,visits[8]!,[lateSlot],"manager_reference")).toEqual([]);
  expect(stageMaterialSlots(visits,visits[7]!,[lateSlot],"manager_reference").map(x=>x.id))
   .toEqual(["manager"]);
  expect(stageMaterialSlots(visits,visits[6]!,[lateSlot],"manager_reference").map(x=>x.id))
   .toEqual(["manager"]);
  // Do not resurrect a slot that no longer has a registered current version.
  expect(stageMaterialSlots(visits,visits[1]!,[{
   ...manager,current:null,current_version_id:null,
  }],"manager_reference")).toEqual([]);
 });
 it("review of a newer cycle includes both revised and unchanged approved photos, but no future uploads",()=>{
  const afterRework:ActivityStage[]=[
   {id:"new-review",status:"review",started_at:"2026-11-18T16:00:00Z",entries:[]},
   {id:"new-rework",status:"rework",started_at:"2026-11-18T14:00:00Z",
    entries:[event("upload2",newPhoto.created_at)]},
   {id:"old-review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"old-work",status:"in_progress",started_at:"2026-11-18T10:00:00Z",
    entries:[event("upload1",oldPhoto.created_at)]},
  ];
  const oldOnly:AssetSlot={...slot,id:"old-only",current:oldPhoto,
   current_version_id:"v1",versions:[oldPhoto]};
  expect(latestStageVisits(afterRework).map(s=>s.id))
   .toEqual(["new-review","new-rework","old-work"]);
  const shown=stageMaterialSlots(afterRework,afterRework[0]!,[slot,oldOnly],"ai");
  expect(shown.map(photo=>photo.id)).toEqual(["photo","old-only"]);
  expect(shown[0]?.current?.id).toBe("v2");
  expect(shown[0]?.versions.map(v=>v.id)).toEqual(["v2","v1"]);
  expect(shown[1]?.current?.id).toBe("v1");
  expect(shown[1]?.versions.map(v=>v.id)).toEqual(["v1"]);
  // History has BOTH review visits and the original photo upload.
  expect(flattenTaskHistory(afterRework).flatMap(item=>
   item.entry.groupedUploads?.map(photo=>photo.id)??[]).sort())
   .toEqual(["upload1","upload2"]);
 });
 it("keeps every photo that passed a closed creator review, using the version at that time",()=>{
  const initial=version("creator-unchanged",1,"2026-11-18T10:20:00Z");
  const changedBefore=version("creator-before",1,"2026-11-18T10:30:00Z");
  const changedDuringRework=version("creator-revised",2,"2026-11-18T14:30:00Z");
  const revisedAfterReview=version("creator-future",3,"2026-11-18T19:00:00Z");
  const unchanged:AssetSlot={...slot,id:"unchanged",current:initial,
   current_version_id:initial.id,versions:[initial],review_state:"approved"};
  const revised:AssetSlot={...slot,id:"changed",current:revisedAfterReview,
   current_version_id:revisedAfterReview.id,
   versions:[changedBefore,changedDuringRework,revisedAfterReview]};
  const introducedAfterReviewVersion=version("introduced-later",1,"2026-11-18T20:00:00Z");
  const introducedAfterReview:AssetSlot={...slot,id:"future-only",
   current:introducedAfterReviewVersion,current_version_id:introducedAfterReviewVersion.id,
   versions:[introducedAfterReviewVersion]};
  const visits:ActivityStage[]=[
   {id:"another-stage",status:"testing",started_at:"2026-11-18T18:00:00Z",entries:[]},
   {id:"second-review",status:"review",started_at:"2026-11-18T16:00:00Z",entries:[]},
   {id:"rework",status:"rework",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"first-review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"first-work",status:"in_progress",started_at:"2026-11-18T10:00:00Z",entries:[]},
  ];
  const shown=stageMaterialSlots(visits,visits[1]!,[unchanged,revised,introducedAfterReview],"ai");
  expect(shown.map(s=>s.id)).toEqual(["unchanged","changed"]);
  expect(shown.find(s=>s.id==="unchanged")?.current?.id).toBe(initial.id);
  expect(shown.find(s=>s.id==="changed")?.current?.id).toBe(changedDuringRework.id);
  expect(shown.find(s=>s.id==="changed")?.versions.map(v=>v.id))
   .toEqual([changedDuringRework.id,changedBefore.id]);
  // An older review still shows the ORIGINAL version, not later corrections.
  const first=stageMaterialSlots(visits,visits[3]!,[unchanged,revised],"ai");
  expect(first.map(s=>s.id)).toEqual(["unchanged","changed"]);
  expect(first.find(s=>s.id==="changed")?.current?.id).toBe(changedBefore.id);
 });
 it("keeps unchanged and corrected designs in an earlier design-review stage",()=>{
  const original=version("design-original",1,"2026-11-18T09:00:00Z");
  const old=version("design-old",1,"2026-11-18T09:30:00Z");
  const correction=version("design-corrected",2,"2026-11-18T14:30:00Z");
  const unaffected:AssetSlot={...slot,id:"design-unchanged",kind:"design",
   current:original,current_version_id:original.id,versions:[original]};
  const updated:AssetSlot={...slot,id:"design-updated",kind:"design",
   current:correction,current_version_id:correction.id,versions:[old,correction]};
  const visits:ActivityStage[]=[
   {id:"completed",status:"completed",started_at:"2026-11-18T18:00:00Z",entries:[]},
   {id:"design-approval",status:"design_review",started_at:"2026-11-18T16:00:00Z",entries:[]},
   {id:"design-rework",status:"design_rework",started_at:"2026-11-18T14:00:00Z",entries:[]},
   {id:"old-approval",status:"design_review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"design",status:"design",started_at:"2026-11-18T08:00:00Z",entries:[]},
  ];
  const passed=stageMaterialSlots(visits,visits[1]!,[unaffected,updated],"design");
  expect(passed.map(s=>s.id)).toEqual(["design-unchanged","design-updated"]);
  expect(passed.find(s=>s.id==="design-updated")?.current?.id).toBe(correction.id);
  const oldPassed=stageMaterialSlots(visits,visits[3]!,[unaffected,updated],"design");
  expect(oldPassed.map(s=>s.id)).toEqual(["design-unchanged","design-updated"]);
  expect(oldPassed.find(s=>s.id==="design-updated")?.current?.id).toBe(old.id);
 });
 it("does not fill a completed or ready stage with older photo groups",()=>{
  const ready:ActivityStage={id:"ready",status:"ready",started_at:"2026-11-18T18:00:00Z",entries:[]};
  const full=[ready,...stages];
  expect(stageMaterialSlots(full,ready,[slot],"ai")).toEqual([]);
  expect(stageMaterialSlots(full,ready,[slot],"manager_reference")).toEqual([]);
 });
 it("keeps ALL historical upload events despite hiding earlier stage visits",()=>{
  expect(flattenTaskHistory(stages).flatMap(s=>s.entry.groupedUploads?.map(u=>u.id)??[]).sort())
   .toEqual(["upload1","upload2"]);
 });
});
