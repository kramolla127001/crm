import {describe,expect,it} from "vitest";
import {canChoosePhotoVersion} from "@/lib/material-gallery";
import type {AssetKind,ReviewState,TaskStatus} from "@/lib/types";

describe("Photo version choice eligibility",()=>{
 const kinds:AssetKind[]=["ai","design","manager_reference","stylist_reference","test_screenshot"];
 const states:ReviewState[]=["pending","approved","rejected"];
 const statuses:TaskStatus[]=[
  "to_do","stylist","in_progress","review","rework",
  "ready","testing","design","design_review","design_rework","completed","cancelled",
 ];
 it("permits only pending/rejected AI photos during creator rework",()=>{
  for(const state of states){
   expect(canChoosePhotoVersion("ai","rework",state)).toBe(state!=="approved");
  }
 });
 it("permits only pending/rejected design photos during design rework",()=>{
  for(const state of states){
   expect(canChoosePhotoVersion("design","design_rework",state)).toBe(state!=="approved");
  }
 });
 it("rejects all other combinations including review, approved, and non-review assets",()=>{
  for(const kind of kinds){
   for(const status of statuses){
    for(const state of states){
     const expected=(kind==="ai"&&status==="rework"||kind==="design"&&status==="design_rework") &&
      (state==="pending"||state==="rejected");
     expect(canChoosePhotoVersion(kind,status,state)).toBe(expected);
    }
   }
  }
 });
});
