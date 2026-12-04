import {describe,expect,it} from "vitest";
import {hasStylistStage,versionForHistoryEvent} from "@/components/tasks/detail/task-history-media";
import type {ActivityEntry,ActivityStage} from "@/lib/task-activity";
import type {AssetSlot} from "@/lib/types";

const entry=(slotId:string,version:number):ActivityEntry=>({
 id:`${slotId}-v${version}`,actor_id:"employee",action:"asset_version",
 created_at:"2026-11-18T10:00:00Z",source:"event",status:"in_progress",
 details:{slot_id:slotId,kind:"ai",version},
});
const stage=(status:ActivityStage["status"],at:string,id:string):ActivityStage=>({
 id,status,started_at:at,entries:[],
});
const slots:AssetSlot[]=[
 {
  id:"slot-a",kind:"ai",task_id:"t",slot_number:1,review_state:"pending",
  created_at:"2026-11-18T09:00:00Z",current_version_id:"a2",current:null,
  versions:[
   {id:"a1",slot_id:"slot-a",created_at:"2026-11-18T10:00:00Z",
    created_by:"employee",storage_path:"a1",filename:"first.png",version_number:1,mime_type:"image/png"},
   {id:"a2",slot_id:"slot-a",created_at:"2026-11-18T13:00:00Z",
    created_by:"employee",storage_path:"a2",filename:"reworked.png",version_number:2,mime_type:"image/png"},
  ],
 },
 {
  id:"slot-b",kind:"stylist_reference",task_id:"t",slot_number:2,review_state:"pending",
  created_at:"2026-11-18T09:00:00Z",current_version_id:"b1",current:null,
  versions:[{id:"b1",slot_id:"slot-b",created_at:"2026-11-18T10:00:00Z",
   created_by:"employee",storage_path:"b1",filename:"stylist.png",version_number:1,mime_type:"image/png"}],
 },
];
describe("Historical images in their exact upload activity entries",()=>{
 it("matches the version by slot ID and version number, not timestamp",()=>{
  expect(versionForHistoryEvent(entry("slot-a",1),slots)?.version.id).toBe("a1");
  expect(versionForHistoryEvent(entry("slot-a",2),slots)?.version.id).toBe("a2");
  expect(versionForHistoryEvent(entry("slot-b",1),slots)?.version.id).toBe("b1");
  expect(versionForHistoryEvent(entry("slot-b",1),slots)?.kind).toBe("stylist_reference");
 });
 it("does not show an unrelated photo for comments, stage changes or missing versions",()=>{
  expect(versionForHistoryEvent({...entry("slot-a",1),action:"comment",source:"comment"},slots)).toBeNull();
  expect(versionForHistoryEvent({...entry("slot-a",1),action:"change_status"},slots)).toBeNull();
  expect(versionForHistoryEvent(entry("slot-a",9),slots)).toBeNull();
  expect(versionForHistoryEvent(entry("inaccessible-slot",1),slots)).toBeNull();
  expect(versionForHistoryEvent({...entry("slot-a",1),details:{kind:"ai"}},slots)).toBeNull();
 });
 it("does not infer a stylist stage from a photo, assignment or optional review",()=>{
  expect(hasStylistStage([stage("review","2026-11-18T12:00:00Z","a")])).toBe(false);
  expect(hasStylistStage([stage("stylist","2026-11-18T10:00:00Z","b")])).toBe(true);
 });
});
