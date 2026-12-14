import {describe,expect,it} from "vitest";
import {canManageCategories,hasPermission} from "@/lib/permissions";
import type {Profile} from "@/lib/types";

const user=(permissions:string[],role="custom"):Profile=>({
 id:"staff",role,permissions,active:true,full_name:"Сотрудник",telegram:null,
});

describe("Category administration permission boundaries",()=>{
 it("opens the category section for view-only users without allowing edits",()=>{
  const actor=user(["categories.view"]);
  expect(canManageCategories(actor)).toBe(true);
  expect(hasPermission(actor,"categories.create")).toBe(false);
  expect(hasPermission(actor,"categories.edit_name")).toBe(false);
 });
 it("permits access to the section when only one granular action was granted",()=>{
  expect(canManageCategories(user(["categories.edit_deadline"]))).toBe(true);
  expect(canManageCategories(user(["categories.delete"]))).toBe(true);
  expect(canManageCategories(user([]))).toBe(false);
 });
 it("preserves the system-wide superuser bypass",()=>{
  expect(canManageCategories(user(["*"],"superuser"))).toBe(true);
  expect(hasPermission(user(["*"],"superuser"),"categories.delete")).toBe(true);
 });
});
