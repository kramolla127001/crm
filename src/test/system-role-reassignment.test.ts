import {describe,expect,it} from "vitest";
import {availableActions,canEditTaskField,canRemoveAsset,uploadableKinds,isResponsibleManager} from "@/lib/permissions";
import {applyFilters,isMine} from "@/lib/filters";
import {filterTasksByReadPermissions} from "@/lib/task-read-access";
import type {Profile,Task} from "@/lib/types";

const profile=(id:string,permissions:string[]):Profile=>({
 id,role:"sales_manager",active:true,permissions,full_name:id,telegram:null,
});
const original=profile("original",["tasks.view_own","tasks.edit_own","tasks.cancel_own",
 "testing.start","testing.finish","files.upload_manager","files.upload_test"]);
const replacement=profile("replacement",original.permissions??[]);
const task={
 id:"task",number:50,created_by:original.id,manager_id:replacement.id,creator_id:null,
 stylist_id:null,designer_id:null,status:"ready",priority:"Medium",current_cycle:0,
} as Task;

describe("Responsible manager reassignment",()=>{
 it("retains the original initiator while making the new manager responsible",()=>{
  expect(task.created_by).toBe(original.id);
  expect(isMine(task,original.id)).toBe(true);
  expect(isMine(task,replacement.id)).toBe(true);
  expect(applyFilters([task],{scope:"mine"},replacement.id)).toEqual([task]);
  expect(isResponsibleManager(task,original.id)).toBe(false);
  expect(isResponsibleManager(task,replacement.id)).toBe(true);
 });
 it("transfers testing and manager uploads to the replacement",()=>{
  expect(availableActions(task,replacement)).toContain("start_test");
  expect(availableActions(task,original)).not.toContain("start_test");
  expect(uploadableKinds(task,replacement)).not.toContain("manager_reference");
  expect(uploadableKinds({...task,status:"testing"},replacement))
   .toContain("manager_reference");
  expect(uploadableKinds(task,original)).not.toContain("manager_reference");
  expect(canRemoveAsset(task,replacement,"manager_reference")).toBe(true);
  expect(canRemoveAsset(task,original,"manager_reference")).toBe(false);
 });
 it("restricts edit_own to the responsible manager",()=>{
  expect(canEditTaskField(task,replacement,"description")).toBe(true);
  expect(canEditTaskField(task,original,"description")).toBe(false);
 });
 it("separates manager ownership from column-based read access",()=>{
  expect(filterTasksByReadPermissions([task],replacement,["testing.queue"])).toEqual([task]);
  expect(filterTasksByReadPermissions([task],profile("outsider",["tasks.view_own"]),["testing.queue"]))
   .toEqual([task]);
  expect(filterTasksByReadPermissions([task],replacement)).toEqual([]);
  expect(filterTasksByReadPermissions([task],replacement,["design.queue"])).toEqual([]);
 });
 it("gives the second manager own tasks and co-responsible workflow privileges",()=>{
  const co=profile("second-manager",original.permissions??[]);
  const shared={...task,secondary_manager_id:co.id} as Task;
  expect(isMine(shared,co.id)).toBe(true);
  expect(applyFilters([shared],{scope:"mine"},co.id)).toEqual([shared]);
  expect(isResponsibleManager(shared,co.id)).toBe(true);
  expect(availableActions(shared,co)).toContain("start_test");
  expect(uploadableKinds(shared,co)).not.toContain("manager_reference");
  expect(uploadableKinds({...shared,status:"testing"},co))
   .toContain("manager_reference");
  expect(canEditTaskField(shared,co,"description")).toBe(true);
  expect(canRemoveAsset(shared,co,"manager_reference")).toBe(true);
  expect(isResponsibleManager(shared,original.id)).toBe(false);
 });
 it("falls back to the initiator until a manager is assigned",()=>{
  const unassigned={...task,manager_id:null} as Task;
  expect(isResponsibleManager(unassigned,original.id)).toBe(true);
  expect(availableActions(unassigned,original)).toContain("start_test");
 });
});
