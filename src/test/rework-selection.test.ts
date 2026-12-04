import { describe, expect, it } from "vitest";
import { availableReworkSelection, selectableReworkSlots, validReworkSelection } from "@/lib/rework-selection";
import type { AssetSlot } from "@/lib/types";

const makeSlot=(id:string,kind:"ai"|"design",hasFile=true):AssetSlot=>({
 id,task_id:"task",kind,slot_number:1,review_state:"pending",
 current_version_id:hasFile?id:null,created_at:"2026-11-17T00:00:00Z",
 current:hasFile?{id,slot_id:id,version_number:1,storage_path:id,filename:"photo.png",
  mime_type:"image/png",created_at:"2026-11-17T00:00:00Z",created_by:null}:null,versions:[],
});

describe("Review image selection",()=>{
 it("allows AI only in its review stage and for reviewers",()=>{
  expect(availableReworkSelection("review",["reject_ai"])).toBe("reject_ai");
  expect(availableReworkSelection("in_progress",["reject_ai"])).toBeNull();
  expect(availableReworkSelection("review",[])).toBeNull();
 });
 it("allows design selection only at its review stage",()=>{
  expect(availableReworkSelection("design_review",["reject_design"])).toBe("reject_design");
  expect(availableReworkSelection("review",["reject_design"])).toBeNull();
 });
 it("excludes unrelated or fileless slots",()=>{
  const files=[makeSlot("ai1","ai"),makeSlot("ai2","ai",false),makeSlot("design1","design")];
  expect(selectableReworkSlots(files,"reject_ai").map(s=>s.id)).toEqual(["ai1"]);
  expect(selectableReworkSlots(files,"reject_design").map(s=>s.id)).toEqual(["design1"]);
  expect(selectableReworkSlots(files,null)).toEqual([]);
 });
 it("only reveals the rework action when at least one eligible photo is selected",()=>{
  const files=[makeSlot("ai1","ai")];
  expect(validReworkSelection([],files)).toEqual([]);
  expect(validReworkSelection(["deleted"],files)).toEqual([]);
  expect(validReworkSelection(["ai1","deleted"],files)).toEqual(["ai1"]);
 });
});
