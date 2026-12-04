import {describe,expect,it} from "vitest";
import {applyQuickTaskFilters,quickFilterCounts,tasksForQuickFilter} from "@/lib/task-quick-filters";
import {filterTasksByReadPermissions} from "@/lib/task-read-access";
import type {Profile,Task} from "@/lib/types";

const creator={
 id:"creator-1",role:"creator",active:true,
 full_name:"Creator",telegram:null,
 permissions:["tasks.claim","ai.submit","tasks.view_queue","tasks.view_own","tasks.view_details"],
} as Profile;
const base={
 id:"one",number:1,status:"to_do",created_by:"someone-else",
 creator_id:null,stylist_id:null,designer_id:null,current_cycle:0,
 deadline_at:"2020-01-01T00:00:00Z",
} as Task;
const tasks:Task[]=[
 {...base,id:"claimable",number:1},
 {...base,id:"assigned",number:2,status:"in_progress",creator_id:creator.id},
 {...base,id:"other-creator",number:3,status:"in_progress",creator_id:"other-creator"},
 {...base,id:"completed",number:4,status:"completed"},
 {...base,id:"future",number:5,deadline_at:"2099-01-01T00:00:00Z"},
];
describe("Access-aware task quick filters",()=>{
 it("counts and displays every item needing an allowed workflow action",()=>{
  const result=tasksForQuickFilter(tasks,creator,"myTurn");
  expect(result.map(t=>t.id)).toEqual(["claimable","assigned","future"]);
  // Unassigned tasks requiring the creator's action need not be in a My-only list.
  expect(result.some(t=>t.created_by!==creator.id&&t.creator_id!==creator.id)).toBe(true);
  expect(quickFilterCounts(tasks,creator).myTurn).toBe(3);
 });
 it("includes all accessible overdue tasks but no closed or future tasks",()=>{
  expect(tasksForQuickFilter(tasks,creator,"overdue").map(t=>t.id))
   .toEqual(["claimable","assigned","other-creator"]);
  expect(quickFilterCounts(tasks,creator).overdue).toBe(3);
 });
 it("never exposes tasks denied by read permissions, without old status lists",()=>{
  const allowed=filterTasksByReadPermissions(tasks,creator,["intake.todo"]);
  expect(tasksForQuickFilter(allowed,creator,"myTurn").map(t=>t.id))
   .toEqual(["claimable","future"]);
  expect(tasksForQuickFilter(allowed,creator,"overdue").map(t=>t.id))
   .toEqual(["claimable"]);
 });
 it("keeps category, number, status, executor and deadline filters active with tags",()=>{
  const options=tasks.map(t=>({...t,category_id:"cat-a",priority:"Medium" as const}));
  const mine={scope:"mine" as const}; // A quick tag always covers all role-accessible tasks.
  expect(applyQuickTaskFilters(options,creator,mine,"myTurn").map(t=>t.id))
   .toEqual(["claimable","assigned","future"]);
  expect(applyQuickTaskFilters(options,creator,{...mine,number:"5"},"myTurn").map(t=>t.id))
   .toEqual(["future"]);
  expect(applyQuickTaskFilters(options,creator,{...mine,status:"creator_work"},"myTurn").map(t=>t.id))
   .toEqual(["assigned"]);
  expect(applyQuickTaskFilters(options,creator,{...mine,category:"another"},"myTurn")).toEqual([]);
  expect(applyQuickTaskFilters(options,creator,{...mine,executor:"other-creator"},"overdue").map(t=>t.id))
   .toEqual(["other-creator"]);
  expect(applyQuickTaskFilters(options,creator,{...mine,deadline:"none"},"overdue")).toEqual([]);
  expect(applyQuickTaskFilters(options,creator,{...mine,priority:"High"},"overdue")).toEqual([]);
 });
 it("combines Ваш ход and Просрочено as an intersection, without leaking inaccessible tasks",()=>{
  const mine={scope:"mine" as const};
  expect(applyQuickTaskFilters(tasks,creator,mine,"both").map(t=>t.id))
   .toEqual(["claimable","assigned"]);
  const accessible=filterTasksByReadPermissions(tasks,creator,["intake.todo","creator.active"]);
  expect(applyQuickTaskFilters(accessible,creator,mine,"both").map(t=>t.id))
   .toEqual(["claimable","assigned"]);
  expect(applyQuickTaskFilters(tasks,creator,{...mine,status:"creator_work"},"both").map(t=>t.id))
   .toEqual(["assigned"]);
  expect(applyQuickTaskFilters(tasks,creator,{...mine,number:"5"},"both"))
   .toEqual([]);
 });
 it("does not modify the selected filters when running a quick mode",()=>{
  const activeFilters={scope:"mine" as const,status:"creator_work" as const,number:"2"};
  const savedSnapshot={...activeFilters};
  expect(applyQuickTaskFilters(tasks,creator,activeFilters,"myTurn").map(t=>t.id))
   .toEqual(["assigned"]);
  expect(activeFilters).toEqual(savedSnapshot);
 });
 it("never identifies action tasks for disabled users",()=>{
  expect(tasksForQuickFilter(tasks,{...creator,active:false},"myTurn")).toEqual([]);
 });
});
