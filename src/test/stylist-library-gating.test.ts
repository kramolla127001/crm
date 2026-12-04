import {describe,expect,it} from "vitest";
import {canUseStylistLibrary} from "@/lib/stylist-library";
import {shouldShowStageMaterialGallery} from "@/lib/material-gallery";
import type {Task,Profile} from "@/lib/types";

const task={status:"stylist",stylist_id:"stylist-1",
 workflow_stage_id:"styling.active",category:{route:"testing"}} as Task;
const actor=(role:string,id="stylist-1",active=true,permissions:string[]=[])=>({
 id,role,active,permissions,
} as Profile);
const library=["files.use_stylist_library"];

describe("Independent stylist library permission",()=>{
 it("allows a role with the grant even when another stylist is assigned",()=>{
  expect(canUseStylistLibrary(task,actor("stylist","somebody-else",true,library))).toBe(true);
  expect(canUseStylistLibrary(task,actor("production_head","manager",true,library))).toBe(true);
  expect(canUseStylistLibrary(task,actor("custom","someone",true,library))).toBe(true);
  expect(canUseStylistLibrary({...task,stylist_id:null},actor("custom","someone",true,library))).toBe(true);
 });
 it("does not require files.upload_stylist or a particular role name",()=>{
  const me=actor("custom","other",true,library);
  expect(canUseStylistLibrary(task,me)).toBe(true);
  expect(me.permissions).not.toContain("files.upload_stylist");
  expect(canUseStylistLibrary(task,actor("stylist"))).toBe(false);
  expect(canUseStylistLibrary(task,actor("production_head"))).toBe(false);
 });
 it("rejects inactive users and missing grants",()=>{
  expect(canUseStylistLibrary(task,actor("stylist","stylist-1",false,library))).toBe(false);
  expect(canUseStylistLibrary(task,actor("custom","other"))).toBe(false);
 });
 it("remains restricted to the active styling substage",()=>{
  const me=actor("custom","someone-else",true,library);
  expect(canUseStylistLibrary({...task,workflow_stage_id:"styling.queue"},me)).toBe(false);
  expect(canUseStylistLibrary({...task,status:"in_progress"},me)).toBe(false);
  expect(canUseStylistLibrary({...task,status:"review"},me)).toBe(false);
 });
 it("retains an empty reference gallery even without upload rights",()=>{
  const granted=canUseStylistLibrary(task,actor("custom","other",true,library));
  expect(shouldShowStageMaterialGallery("stylist","stylist_reference",false,false,true,granted,false)).toBe(true);
  expect(shouldShowStageMaterialGallery("stylist","stylist_reference",false,false,true,false,false)).toBe(false);
 });
});
