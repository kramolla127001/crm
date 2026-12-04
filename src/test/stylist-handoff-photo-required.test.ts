import {describe,expect,it} from "vitest";
import {hasCompletedStylistPhoto,STYLIST_PHOTO_REQUIRED_MESSAGE} from "@/lib/stylist-handoff";
import {statusDestinationAction,statusDestinationUnavailableReason} from "@/lib/task-status-destinations";
import {sidebarSelects} from "@/lib/task-detail-selects";
import type {AssetSlot,Profile,Task} from "@/lib/types";

const stylist:Profile={id:"stylist-1",role:"stylist",active:true,full_name:"Стилист",telegram:null,
 permissions:["styling.finish"]};
const leader:Profile={id:"head",role:"production_head",active:true,full_name:"Руководитель",telegram:null,
 permissions:["tasks.status_override"]};
const task={id:"t",status:"stylist",stylist_id:stylist.id,
 workflow_stage_id:"styling.active",created_by:"manager",creator_id:null,
 designer_id:null,category:{route:"testing"}} as Task;
const slot=(kind:AssetSlot["kind"],options:{current?:boolean;purged?:boolean}={})=>({
 kind,current_version_id:options.current===false?null:"v1",
 current:options.current===false?null:{
  id:"v1",file_purged_at:options.purged?"2026-11-28T00:00:00Z":null,
 },
} as unknown as Pick<AssetSlot,"kind"|"current_version_id"|"current">);

describe("Stylist handoff requires saved stylist photo",()=>{
 it("does not count empty or unrelated galleries",()=>{
  expect(hasCompletedStylistPhoto([])).toBe(false);
  expect(hasCompletedStylistPhoto(null)).toBe(false);
  expect(hasCompletedStylistPhoto([slot("manager_reference"),slot("ai"),slot("design")])).toBe(false);
 });
 it("does not count in-flight uploads or purged revisions",()=>{
  expect(hasCompletedStylistPhoto([slot("stylist_reference",{current:false})])).toBe(false);
  expect(hasCompletedStylistPhoto([slot("stylist_reference",{purged:true})])).toBe(false);
 });
 it("allows a committed stylist reference",()=>{
  expect(hasCompletedStylistPhoto([slot("manager_reference"),slot("stylist_reference")])).toBe(true);
 });
 it("blocks stylist and manager in the status picker while no photo is saved",()=>{
  expect(statusDestinationAction(task,stylist,["finish_stylist"],"in_progress",false)).toBeNull();
  expect(statusDestinationAction(task,leader,["change_status"],"in_progress",false)).toBeNull();
  expect(statusDestinationUnavailableReason(task,stylist,["finish_stylist"],"in_progress",false))
   .toBe(STYLIST_PHOTO_REQUIRED_MESSAGE);
  const menu=sidebarSelects(task,stylist,[],["finish_stylist"],{stylistHasPhoto:false})
   .status;
  expect(menu.options.find(o=>o.value==="in_progress")).toBeUndefined();
  expect(menu.options).toEqual([{value:"styling.active",label:"Стилизация: В работе"}]);
  expect(menu.editable).toBe(false);
 });
 it("unblocks an authorized handoff only after at least one valid photo",()=>{
  expect(statusDestinationAction(task,stylist,["finish_stylist"],"in_progress",true))
   .toBe("finish_stylist");
  expect(statusDestinationAction(task,leader,["change_status"],"in_progress",true))
   .toBe("change_status");
  expect(sidebarSelects(task,stylist,[],["finish_stylist"],{stylistHasPhoto:true})
   .status.options.find(o=>o.value==="in_progress")?.disabled).not.toBe(true);
 });
});
