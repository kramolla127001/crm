import { describe, expect, it } from "vitest";
import { availableActions } from "@/lib/permissions";
import type { Profile,Task } from "@/lib/types";
const asUser=(role:string,permissions:string[]):Profile=>({
 id:"person",role,permissions,active:true,full_name:"Тест",telegram:null,
});
const task=(status:Task["status"]):Task=>({
 id:"task",status,created_by:"someone_else",creator_id:null,stylist_id:null,designer_id:null,
} as Task);
describe("Manual actual dates authorization",()=>{
 it("allows leaders with the new right to fix dates even on a completed request",()=>{
  const head=asUser("production_head",["tasks.edit_dates"]);
  expect(availableActions(task("completed"),head)).toContain("edit_dates");
  expect(availableActions(task("cancelled"),head)).toContain("edit_dates");
 });
 it("does not grant date correction via ordinary edit rights",()=>{
  const staff=asUser("sales_manager",["tasks.edit_own","tasks.view_all"]);
  expect(availableActions(task("to_do"),staff)).not.toContain("edit_dates");
 });
 it("can grant only the actual start-date editor to a custom role",()=>{
  const staff=asUser("custom",["tasks.edit_start_date"]);
  expect(availableActions(task("completed"),staff)).toContain("edit_dates");
  expect(availableActions(task("to_do"),staff)).not.toContain("update");
 });
 it("gives superuser the date editor without a separate role grant",()=>{
  expect(availableActions(task("completed"),asUser("superuser",["*"]))).toContain("edit_dates");
 });
});
