import { describe, expect, it } from "vitest";
import { activeMaterialKind, defaultExpandedMaterialGallery, lastAvailableMaterialGallery, canCollapseMaterialGallery, galleryHandoffAction, hasSubmittableGalleryPhotos, hideManagerReferencesInStage, materialGalleryPresentation, shouldShowStageMaterialGallery } from "@/lib/material-gallery";
import type { AssetKind, TaskStatus } from "@/lib/types";

describe("Stage-aware photo galleries", () => {
  const expected: Record<TaskStatus, AssetKind | null> = {
    to_do:"manager_reference", stylist:"stylist_reference",
    in_progress:"ai", rework:"ai", review:"ai",
    ready:null, testing:"test_screenshot",
    design:"design", design_review:"design", design_rework:"design",
    completed:null, cancelled:null,
  };

  it("identifies the relevant image group for every workflow stage", () => {
    for (const [status, kind] of Object.entries(expected) as [TaskStatus, AssetKind | null][]) {
      expect(activeMaterialKind(status)).toBe(kind);
      if (kind) expect(materialGalleryPresentation(status,kind,false))
        .toEqual(kind==="manager_reference"
          ? {visible:false,defaultExpanded:false}
          : {visible:true,defaultExpanded:true});
    }
  });

  it("hides an empty manager gallery on a new request but shows its photos", () => {
    expect(materialGalleryPresentation("to_do","manager_reference",false))
      .toEqual({visible:false,defaultExpanded:false});
    expect(materialGalleryPresentation("to_do","manager_reference",true))
      .toEqual({visible:true,defaultExpanded:true});
    expect(materialGalleryPresentation("to_do","manager_reference",false,true))
      .toEqual({visible:true,defaultExpanded:true});
    for (const kind of ["stylist_reference","ai","design","test_screenshot"] as const) {
      expect(materialGalleryPresentation("to_do",kind,false))
        .toEqual({visible:false,defaultExpanded:false});
    }
  });

  it("hides empty manager references in every stage but keeps photo and pending galleries", () => {
    for(const status of ["to_do","stylist","in_progress","review","rework",
      "design","design_review","design_rework","testing"] as TaskStatus[]){
      expect(materialGalleryPresentation(status,"manager_reference",false,false))
        .toEqual({visible:false,defaultExpanded:false});
      expect(materialGalleryPresentation(status,"manager_reference",true,false).visible).toBe(true);
      expect(materialGalleryPresentation(status,"manager_reference",false,true).visible).toBe(true);
    }
    for(const status of ["ready","completed","cancelled"] as TaskStatus[]){
      expect(materialGalleryPresentation(status,"manager_reference",false,true).visible).toBe(false);
    }
  });

  it("starts ALL historic galleries folded for each workflow status",()=>{
    const kinds:AssetKind[]=["manager_reference","stylist_reference","ai","design","test_screenshot"];
    for(const status of Object.keys(expected) as TaskStatus[]){
      for(const kind of kinds){
        expect(defaultExpandedMaterialGallery(status,kind,false,true),
          `${status}/${kind}: historic visit`).toBe(false);
        expect(defaultExpandedMaterialGallery(status,kind,true,true),
          `${status}/${kind}: current visit`).toBe(kind===expected[status]);
      }
    }
  });

  it("folds manager references during stylist work but opens stylist uploads",()=>{
    // styling.queue and styling.active both use the same workflow status.
    expect(defaultExpandedMaterialGallery("stylist","manager_reference",true,true)).toBe(false);
    expect(defaultExpandedMaterialGallery("stylist","stylist_reference",true,false)).toBe(true);
    expect(defaultExpandedMaterialGallery("stylist","stylist_reference",false,true)).toBe(false);
    expect(defaultExpandedMaterialGallery("stylist","manager_reference",true,false)).toBe(false);
  });

  it("never auto-expands historical galleries due to pending files",()=>{
    const kinds:AssetKind[]=["manager_reference","stylist_reference","ai","design","test_screenshot"];
    for(const status of Object.keys(expected) as TaskStatus[])
      for(const kind of kinds)
        expect(defaultExpandedMaterialGallery(status,kind,false,false,true)).toBe(false);
    expect(defaultExpandedMaterialGallery("in_progress","ai",true,false,true)).toBe(true);
    expect(defaultExpandedMaterialGallery("design","design",true,false,true)).toBe(true);
  });

  it("folds earlier sections with photos, hides empty future sections", () => {
    expect(materialGalleryPresentation("stylist","manager_reference",true))
      .toEqual({visible:true,defaultExpanded:false});
    expect(materialGalleryPresentation("stylist","stylist_reference",false))
      .toEqual({visible:true,defaultExpanded:true});
    expect(materialGalleryPresentation("stylist","ai",false))
      .toEqual({visible:false,defaultExpanded:false});
    expect(materialGalleryPresentation("in_progress","stylist_reference",true))
      .toEqual({visible:true,defaultExpanded:false});
  });

  it("keeps other stage-owned upload galleries visible even when empty", () => {
    for(const [status,kind] of [
      ["stylist","stylist_reference"],["in_progress","ai"],
      ["review","ai"],["design","design"],["testing","test_screenshot"],
    ] as [TaskStatus,AssetKind][]) {
      expect(materialGalleryPresentation(status,kind,false))
        .toEqual({visible:true,defaultExpanded:true});
    }
  });

  it("handles rework, review, completion and optional route branches", () => {
    expect(materialGalleryPresentation("design_rework","design",false))
      .toEqual({visible:true,defaultExpanded:true});
    expect(materialGalleryPresentation("testing","test_screenshot",false))
      .toEqual({visible:true,defaultExpanded:true});
    expect(materialGalleryPresentation("ready","ai",true))
      .toEqual({visible:true,defaultExpanded:false});
    expect(materialGalleryPresentation("completed","design",true))
      .toEqual({visible:true,defaultExpanded:false});
    expect(materialGalleryPresentation("cancelled","manager_reference",true))
      .toEqual({visible:false,defaultExpanded:false});
  });

  it("hides manager references on ready/completed/cancelled while retaining earlier stages", () => {
    for(const status of ["ready","completed","cancelled"] as const){
      expect(hideManagerReferencesInStage(status,"manager_reference")).toBe(true);
      expect(materialGalleryPresentation(status,"manager_reference",true,true))
        .toEqual({visible:false,defaultExpanded:false});
      expect(materialGalleryPresentation(status,"ai",true).visible).toBe(true);
    }
    for(const status of ["to_do","stylist","in_progress","review","rework","testing",
      "design","design_review","design_rework"] as const){
      expect(hideManagerReferencesInStage(status,"manager_reference")).toBe(false);
      expect(materialGalleryPresentation(status,"manager_reference",true).visible).toBe(true);
    }
  });

  it("keeps ongoing uploads visible but folded if they do not belong to the stage", () => {
    expect(materialGalleryPresentation("ready","design",false,true))
      .toEqual({visible:true,defaultExpanded:false});
    expect(materialGalleryPresentation("ready","design",false,false))
      .toEqual({visible:false,defaultExpanded:false});
    expect(materialGalleryPresentation("design","design",false,true))
      .toEqual({visible:true,defaultExpanded:true});
  });

  it("defaults to exactly one expanded gallery for each active stage", () => {
    const kinds:AssetKind[]=["manager_reference","stylist_reference","ai","test_screenshot","design"];
    for (const [stage,related] of Object.entries(expected) as [TaskStatus,AssetKind|null][]) {
      const expanded=kinds.filter(kind=>
        materialGalleryPresentation(stage,kind,true).defaultExpanded);
      expect(expanded,stage).toEqual(related?[related]:[]);
      // A background upload must not open an unrelated group.
      for (const kind of kinds) {
        expect(materialGalleryPresentation(stage,kind,true,true).defaultExpanded)
          .toBe(kind===related);
      }
    }
  });
});

describe("Consistent empty-gallery visibility across all task stages", () => {
  const statuses: TaskStatus[] = [
    "to_do","stylist","in_progress","review","rework","ready",
    "testing","design","design_review","design_rework","completed","cancelled",
  ];
  const kinds: AssetKind[] = [
    "manager_reference","stylist_reference","ai","design","test_screenshot",
  ];
  it("hides every empty gallery in historical or read-only visits", () => {
    for(const status of statuses) for(const kind of kinds) {
      expect(shouldShowStageMaterialGallery(status,kind,false,false,false,false),
        `${status} / ${kind}`).toBe(false);
      expect(shouldShowStageMaterialGallery(status,kind,false,false,true,false),
        `${status} / ${kind}`).toBe(false);
    }
  });
  it("keeps photos visible on historical visits and hides manager references in closed stages", () => {
    for(const status of statuses) for(const kind of kinds) {
      expect(shouldShowStageMaterialGallery(status,kind,true,false,false,false))
        .toBe(!hideManagerReferencesInStage(status,kind));
    }
  });
  it("preserves in-progress uploads and current-stage upload controls", () => {
    for(const [status,kind] of [
      ["stylist","stylist_reference"],["in_progress","ai"],
      ["rework","ai"],["design","design"],["design_rework","design"],
      ["testing","test_screenshot"],
    ] as [TaskStatus,AssetKind][]) {
      expect(shouldShowStageMaterialGallery(status,kind,false,false,true,true)).toBe(true);
      expect(shouldShowStageMaterialGallery(status,kind,false,true,true,false)).toBe(true);
    }
  });
  it("keeps a workflow handoff available even without upload permission", () => {
    expect(shouldShowStageMaterialGallery("testing","test_screenshot",false,false,true,false,true))
      .toBe(true);
    expect(shouldShowStageMaterialGallery("stylist","stylist_reference",false,false,true,false,true))
      .toBe(true);
    expect(shouldShowStageMaterialGallery("stylist","stylist_reference",false,false,true,false,true,true))
      .toBe(false);
    expect(shouldShowStageMaterialGallery("review","ai",false,false,true,false,false))
      .toBe(false);
    expect(shouldShowStageMaterialGallery("design_review","design",false,false,true,false,false))
      .toBe(false);
  });
  it("blocks all queued producer galleries for every role, including with old materials",()=>{
    for(const status of ["stylist","ready"] as TaskStatus[])
     for(const kind of ["stylist_reference","ai","design","test_screenshot"] as AssetKind[]){
      expect(shouldShowStageMaterialGallery(status,kind,false,false,true,true,true,true))
       .toBe(false);
      expect(shouldShowStageMaterialGallery(status,kind,true,true,true,true,true,true))
       .toBe(false);
     }
    expect(shouldShowStageMaterialGallery("stylist","manager_reference",true,false,true,false,false,true))
     .toBe(true);
    expect(shouldShowStageMaterialGallery("stylist","manager_reference",false,false,true,true,false,true))
     .toBe(false);
    expect(shouldShowStageMaterialGallery("to_do","manager_reference",false,false,true,true,false,false))
     .toBe(true);
    expect(shouldShowStageMaterialGallery("to_do","manager_reference",false,false,true,false,false,false))
     .toBe(false);
  });

  it("hides empty optional manager references except at initial intake with upload rights", () => {
    for(const status of statuses) {
      expect(shouldShowStageMaterialGallery(status,"manager_reference",false,false,true,true))
        .toBe(status==="to_do");
      expect(shouldShowStageMaterialGallery(status,"manager_reference",false,true,true,true))
        .toBe(!hideManagerReferencesInStage(status,"manager_reference"));
    }
  });
});

describe("Multiple material galleries in one stage", () => {
 it("preserves a lone manager reference gallery without a collapse control", () => {
  expect(canCollapseMaterialGallery("manager_reference",1)).toBe(false);
  expect(canCollapseMaterialGallery("manager_reference",0)).toBe(false);
 });
 it("enables every gallery when there are two or more visible types", () => {
  expect(materialGalleryPresentation("in_progress","manager_reference",true).visible).toBe(true);
  expect(materialGalleryPresentation("in_progress","ai",false).visible).toBe(true);
  for(const kind of ["manager_reference","ai","stylist_reference","design","test_screenshot"] as AssetKind[]) {
   expect(canCollapseMaterialGallery(kind,2)).toBe(true);
   expect(canCollapseMaterialGallery(kind,3)).toBe(true);
  }
 });
 it("keeps the regular collapsible controls for non-manager galleries", () => {
  expect(canCollapseMaterialGallery("ai",1)).toBe(true);
  expect(canCollapseMaterialGallery("design",1)).toBe(true);
 });
 it("lets a lone manager-reference gallery collapse outside its own stage",()=>{
  expect(canCollapseMaterialGallery("manager_reference",1,"to_do")).toBe(false);
  for(const status of ["stylist","review","design_review","ready","completed","cancelled"] as TaskStatus[]) {
   expect(canCollapseMaterialGallery("manager_reference",1,status),status).toBe(true);
   expect(materialGalleryPresentation(status,"manager_reference",true).defaultExpanded).toBe(false);
  }
  // Multiple galleries can always be manually opened/closed.
  expect(canCollapseMaterialGallery("manager_reference",2,"to_do")).toBe(true);
 });
});


describe("Auto-opening the last accessible gallery within the current workflow visit",()=>{
 const order:AssetKind[]=[
  "manager_reference","stylist_reference","ai","design","test_screenshot",
 ];
 it("opens the last visible gallery, not necessarily the kind attached to the status",()=>{
  expect(lastAvailableMaterialGallery(["manager_reference"],true)).toBe("manager_reference");
  expect(lastAvailableMaterialGallery(["manager_reference","stylist_reference"],true))
   .toBe("stylist_reference");
  expect(lastAvailableMaterialGallery(["manager_reference","stylist_reference","ai"],true))
   .toBe("ai");
  expect(lastAvailableMaterialGallery(["stylist_reference","design"],true)).toBe("design");
  expect(lastAvailableMaterialGallery(["design","test_screenshot"],true))
   .toBe("test_screenshot");
 });
 it("never opens a gallery in a historical visit or when no gallery is rendered",()=>{
  expect(lastAvailableMaterialGallery([],true)).toBeNull();
  for(const available of [[],["manager_reference"],order] as AssetKind[][])
   expect(lastAvailableMaterialGallery(available,false)).toBeNull();
 });
 it("falls back to manager references when the current stylist gallery is inaccessible",()=>{
  const visible=order.filter(kind=>shouldShowStageMaterialGallery(
   "stylist",kind,kind==="manager_reference",false,true,false,false));
  expect(visible).toEqual(["manager_reference"]);
  expect(lastAvailableMaterialGallery(visible,true)).toBe("manager_reference");
  const withStylist=order.filter(kind=>shouldShowStageMaterialGallery(
   "stylist",kind,kind==="manager_reference"||kind==="stylist_reference",
   false,true,kind==="stylist_reference",false));
  expect(withStylist).toEqual(["manager_reference","stylist_reference"]);
  expect(lastAvailableMaterialGallery(withStylist,true)).toBe("stylist_reference");
 });
 it("applies to every live status including review, rework, ready, done and cancelled",()=>{
  const statuses:TaskStatus[]=[
   "to_do","stylist","in_progress","review","rework","ready",
   "testing","design","design_review","design_rework","completed","cancelled",
  ];
  for(const status of statuses){
   const relevant=activeMaterialKind(status);
   const visible=order.filter(kind=>shouldShowStageMaterialGallery(
    status,kind,kind==="manager_reference"||kind==="ai",
    false,true,kind===relevant,false));
   expect(lastAvailableMaterialGallery(visible,true),status)
    .toBe(visible.at(-1)??null);
   expect(lastAvailableMaterialGallery(visible,false),status).toBeNull();
  }
 });
 it("selects exactly one default even with multiple historical materials",()=>{
  for(let n=1;n<=order.length;n++){
   const visible=order.slice(0,n);
   const selected=lastAvailableMaterialGallery(visible,true);
   expect(visible.filter(kind=>kind===selected)).toEqual([visible[n-1]]);
  }
 });
});

describe("AI and design handoff eligibility",()=>{
 const saved=(kind:AssetKind,review_state:"pending"|"approved"|"rejected"="pending")=>({
  kind,current_version_id:"photo-1",review_state,
 });
 const empty=(kind:AssetKind)=>({kind,current_version_id:null,review_state:"pending" as const});

 it("disables submission without a saved image for creator and designer",()=>{
  for(const [kind,status] of [["ai","in_progress"],["design","design"],
   ["ai","rework"],["design","design_rework"]] as const){
   expect(hasSubmittableGalleryPhotos(kind,status,null)).toBe(false);
   expect(hasSubmittableGalleryPhotos(kind,status,[])).toBe(false);
   expect(hasSubmittableGalleryPhotos(kind,status,[empty(kind)])).toBe(false);
   expect(hasSubmittableGalleryPhotos(kind,status,[saved(kind)])).toBe(true);
   expect(hasSubmittableGalleryPhotos(kind,status,[saved("stylist_reference")])).toBe(false);
  }
 });

 it("disables repeat submission until rejected photos have been corrected",()=>{
  expect(hasSubmittableGalleryPhotos("ai","rework",[
   saved("ai"),saved("ai","rejected")])).toBe(false);
  expect(hasSubmittableGalleryPhotos("design","design_rework",[
   saved("design"),saved("design","rejected")])).toBe(false);
  expect(hasSubmittableGalleryPhotos("design","design_rework",[
   saved("design"),empty("design")])).toBe(false);
  expect(hasSubmittableGalleryPhotos("ai","rework",[
   saved("ai"),saved("ai","approved")])).toBe(true);
  expect(hasSubmittableGalleryPhotos("design","design_rework",[
   saved("design"),saved("design","approved")])).toBe(true);
 });

 it("does not impose rework validation on a normal submission",()=>{
  expect(hasSubmittableGalleryPhotos("ai","in_progress",[saved("ai","rejected")])).toBe(true);
  expect(hasSubmittableGalleryPhotos("design","design",[saved("design","rejected")])).toBe(true);
 });
});

describe("Stage gallery handoff navigation",()=>{
 const permitted=["finish_stylist","submit_ai","submit_design","finish_test"] as const;
 it("places all four workflow buttons only in the matching active gallery",()=>{
  expect(galleryHandoffAction("stylist","stylist_reference",true,permitted,"styling.active")).toBe("finish_stylist");
  expect(galleryHandoffAction("stylist","stylist_reference",true,permitted,"styling.queue")).toBeNull();
  expect(galleryHandoffAction("stylist","stylist_reference",true,permitted)).toBeNull();
  expect(galleryHandoffAction("in_progress","ai",true,permitted)).toBe("submit_ai");
  expect(galleryHandoffAction("design","design",true,permitted)).toBe("submit_design");
  expect(galleryHandoffAction("testing","test_screenshot",true,permitted)).toBe("finish_test");
 });
 it("keeps historical stages and unrelated photo groups free of handoff buttons",()=>{
  for(const [status,kind] of [
   ["stylist","stylist_reference"],["in_progress","ai"],["design","design"],
   ["testing","test_screenshot"],
  ] as const){
   expect(galleryHandoffAction(status,kind,false,permitted)).toBeNull();
  }
  expect(galleryHandoffAction("in_progress","stylist_reference",true,permitted)).toBeNull();
  expect(galleryHandoffAction("stylist","manager_reference",true,permitted)).toBeNull();
  expect(galleryHandoffAction("design","manager_reference",true,permitted)).toBeNull();
  expect(galleryHandoffAction("testing","ai",true,permitted)).toBeNull();
  expect(galleryHandoffAction("review","ai",true,permitted)).toBeNull();
  expect(galleryHandoffAction("rework","ai",true,permitted)).toBeNull();
  expect(galleryHandoffAction("design_rework","design",true,permitted)).toBeNull();
 });
 it("does not expose an action when the assigned role lacks its permission",()=>{
  expect(galleryHandoffAction("stylist","stylist_reference",true,[],"styling.active")).toBeNull();
  expect(galleryHandoffAction("in_progress","ai",true,["submit_design"])).toBeNull();
  expect(galleryHandoffAction("design","design",true,["submit_ai"])).toBeNull();
  expect(galleryHandoffAction("testing","test_screenshot",true,[])).toBeNull();
  expect(galleryHandoffAction("testing","test_screenshot",true,["submit_ai"])).toBeNull();
 });
});
