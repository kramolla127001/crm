import {describe,expect,it} from "vitest";
import {archivePhotos,archiveSnapshotTask,archiveStatusLabel,ARCHIVE_PHASE_LABELS,groupArchivedPhotoVersions} from "@/lib/phase-archive-view";
import type {PhaseArchiveDetail,PhaseArchiveSummary} from "@/lib/api";
import type {Category,Profile} from "@/lib/types";

const summary:PhaseArchiveSummary={
 run_id:"run-1",task_id:"task-1",phase:"styling",iteration:2,
 assignee_id:"stylist-1",captured_at:"2026-11-20T12:00:00Z",
 number:42,ld_article:"LD-ARCHIVED",priority:"High",category_id:"cat-1",
};
const detail:PhaseArchiveDetail={
 run_id:"run-1",task_id:"task-1",captured_at:summary.captured_at,event_cutoff_id:41,
 phase:"styling",iteration:2,assignee_id:"stylist-1",completed_at:summary.captured_at,
 task_snapshot:{
  id:"task-1",number:42,ld_article:"LD-ARCHIVED",priority:"High",
  // The live task advanced to creator work before the snapshot was captured.
  status:"in_progress",archive_status:"stylist",
  creator_id:"creator-1",stylist_id:"stylist-1",created_by:"manager-1",
  category_id:"cat-1",description:"Frozen original",product_url:"https://example.com/item",
  created_at:"2026-11-17T08:00:00Z",
 },
 file_versions:[
  {version_id:"v1",kind:"stylist_reference",path:"archive/ref.jpg",filename:"ref.jpg",
   created_at:"2026-11-20T09:00:00Z",version_number:2},
  {version_id:"future",kind:"ai",path:"live/future.jpg",filename:"future.jpg",
   created_at:"2026-11-21T09:00:00Z",version_number:1},
  {version_id:"empty",kind:"design",path:"",filename:"missing.jpg",version_number:1},
 ],
 event_snapshot:{events:[],comments:[],stage_comments:[]},
};
describe("Read-only phase archive task projection",()=>{
 it("uses the captured task fields, not later live task state or a live API read",()=>{
  const profiles=[
   {id:"creator-1",full_name:"Креатор"} as Profile,
   {id:"stylist-1",full_name:"Стилист"} as Profile,
   {id:"manager-1",full_name:"Менеджер"} as Profile,
  ];
  const category={id:"cat-1",name:"Историческая категория"} as Category;
  const projected=archiveSnapshotTask(summary,detail,profiles,[category]);
  expect(projected.status).toBe("stylist");
  expect(projected.description).toBe("Frozen original");
  expect(projected.product_url).toBe("https://example.com/item");
  expect(projected.ld_article).toBe("LD-ARCHIVED");
  expect(projected.creator?.full_name).toBe("Креатор");
  expect(projected.stylist?.full_name).toBe("Стилист");
  expect(projected.manager?.full_name).toBe("Менеджер");
  expect(projected.category?.name).toBe("Историческая категория");
  expect(archiveStatusLabel(summary)).toBe("У стилиста: Готово");
 });
 it("limits photographic materials to versions captured before completion",()=>{
  expect(archivePhotos(detail)).toEqual([{
   id:"v1",path:"archive/ref.jpg",filename:"ref.jpg",kind:"stylist_reference",
   version:2,created_at:"2026-11-20T09:00:00Z",
  }]);
 });
 it("propagates actual purge metadata into archived photo versions",()=>{
  const retired="2026-12-01T10:00:00Z";
  const detailWithPurge:PhaseArchiveDetail={
   ...detail,
   file_versions:[{
    version_id:"v1",slot_id:"slot-a",kind:"ai",path:"archive/v1.webp",
    filename:"v1.webp",version_number:1,
    created_at:"2026-11-20T09:00:00Z",
    is_current:false,file_purged_at:retired,
   },{
    version_id:"v2",slot_id:"slot-a",kind:"ai",path:"archive/v2.webp",
    filename:"v2.webp",version_number:2,
    created_at:"2026-11-20T10:00:00Z",
    is_current:true,file_purged_at:null,
   }],
  };
  const photos=archivePhotos(detailWithPurge);
  expect(photos[0]?.file_purged_at).toBe(retired);
  expect(photos[1]?.file_purged_at).toBeUndefined();
  const grouped=groupArchivedPhotoVersions(photos);
  expect(grouped).toHaveLength(1);
  expect(grouped[0]?.photo.id).toBe("v2");
  expect(grouped[0]?.versions[1]?.file_purged_at).toBe(retired);
 });

 it("groups only revisions of one slot, not separate images, into one tile",()=>{
  const shots=[
   {id:"old",slot_id:"slot-a",kind:"ai",path:"old.jpg",filename:"old.jpg",version:1,created_at:"2026-11-20T08:00:00Z"},
   {id:"new",slot_id:"slot-a",kind:"ai",path:"new.jpg",filename:"new.jpg",version:2,created_at:"2026-11-20T10:00:00Z"},
   {id:"other",slot_id:"slot-b",kind:"ai",path:"other.jpg",filename:"other.jpg",version:1,created_at:"2026-11-20T09:00:00Z"},
  ];
  const result=groupArchivedPhotoVersions(shots);
  expect(result).toHaveLength(2);
  expect(result[0]?.photo.id).toBe("new");
  expect(result[0]?.versions.map(photo=>photo.id)).toEqual(["new","old"]);
  expect(result[1]?.versions.map(photo=>photo.id)).toEqual(["other"]);
  const legacy={id:"old",kind:"ai",path:"old.jpg",filename:"old.jpg",
   version:1,created_at:"2026-11-20T08:00:00Z"};
  expect(groupArchivedPhotoVersions([legacy])[0]?.slotKey).toBe("old");
 });
 it("shows the selected older version if it was reselected before completion",()=>{
  const list=groupArchivedPhotoVersions([
   {id:"v2",slot_id:"slot",kind:"ai",path:"new.jpg",filename:"new.jpg",
    version:2,created_at:"2026-11-20T10:00:00Z",is_current:false},
   {id:"v1",slot_id:"slot",kind:"ai",path:"old.jpg",filename:"old.jpg",
    version:1,created_at:"2026-11-20T08:00:00Z",is_current:true},
  ]);
  expect(list).toHaveLength(1);
  expect(list[0]?.photo.id).toBe("v1");
  expect(list[0]?.versions.map(row=>row.id)).toEqual(["v2","v1"]);
 });
 it("labels all four department Done snapshots independently",()=>{
  expect(ARCHIVE_PHASE_LABELS).toEqual({
   styling:"У стилиста",creator:"У креатора",design:"У дизайнера",testing:"У тестировщика",
  });
  for(const [phase,label] of Object.entries(ARCHIVE_PHASE_LABELS) as
   [PhaseArchiveSummary["phase"],string][]){
   expect(archiveStatusLabel({...summary,phase})).toBe(label+": Готово");
  }
 });
});
