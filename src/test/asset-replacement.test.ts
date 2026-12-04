import { describe, expect, it } from "vitest";
import { canReplaceAsset } from "@/lib/permissions";
import { shouldShowPhotoReviewStatus } from "@/lib/material-gallery";
import type { AssetKind, TaskStatus } from "@/lib/types";

describe("Existing photo replacement permissions", () => {
 it.each(["manager_reference","stylist_reference"] as AssetKind[])(
  "does not version %s references even with upload permission", kind => {
   for (const status of ["to_do","stylist","in_progress","rework","review"] as TaskStatus[]) {
    for (const review of ["pending","approved","rejected"] as const) {
     expect(canReplaceAsset(kind,true,review,status)).toBe(false);
    }
   }
  },
 );
 it("allows repeated AI correction of pending or rejected photos during rework", () => {
  expect(canReplaceAsset("ai",true,"rejected","rework")).toBe(true);
  for(const status of ["to_do","in_progress","review","design","design_rework"] as TaskStatus[]) {
   expect(canReplaceAsset("ai",true,"rejected",status)).toBe(false);
  }
  expect(canReplaceAsset("ai",true,"pending","rework")).toBe(true);
  expect(canReplaceAsset("ai",true,"approved","rework")).toBe(false);
  expect(canReplaceAsset("ai",false,"rejected","rework")).toBe(false);
 });
 it("allows repeated design correction while awaiting re-review",()=>{
  expect(canReplaceAsset("design",true,"rejected","design_rework")).toBe(true);
  expect(canReplaceAsset("design",true,"pending","design_rework")).toBe(true);
  expect(canReplaceAsset("design",true,"approved","design_rework")).toBe(false);
  expect(canReplaceAsset("design",true,"rejected","design")).toBe(false);
  expect(canReplaceAsset("design",true,"rejected","design_review")).toBe(false);
  expect(canReplaceAsset("design",true,"pending","design_review")).toBe(false);
  expect(canReplaceAsset("ai",true,"pending","review")).toBe(false);
  expect(canReplaceAsset("design",false,"rejected","design_rework")).toBe(false);
 });
 it("keeps test screenshots replaceable on their permitted stage",()=>{
  expect(canReplaceAsset("test_screenshot",true,"pending","testing")).toBe(true);
  expect(canReplaceAsset("test_screenshot",true,"pending","review")).toBe(false);
 });
});

describe("Review status placement",()=>{
 it("shows status only for AI in review and design images in design_review",()=>{
  for(const kind of ["manager_reference","stylist_reference","ai","design","test_screenshot"] as AssetKind[]){
   for(const status of ["to_do","stylist","in_progress","review","rework","design","design_review","design_rework","testing"] as TaskStatus[]){
    expect(shouldShowPhotoReviewStatus(kind,status)).toBe(
     kind==="ai"&&status==="review" || kind==="design"&&status==="design_review",
    );
   }
  }
 });
});
