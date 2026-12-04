import {describe,expect,it} from "vitest";
import {TASK_STATUS_DESTINATIONS} from "@/lib/task-status-destinations";
import {statusOptionsByMenuSection,taskStatusTagHeading,TASK_STATUS_SECTION_HEADINGS} from "@/lib/task-status-menu-groups";
import type {Task} from "@/lib/types";

const task={status:"to_do",category:{route:"testing"},stylist_id:null,
 creator_id:null,designer_id:null,workflow_stage_id:null} as Task;

describe("Status dropdown sections",()=>{
 it("shares display headings with task badges, including unified review labels",()=>{
  expect(TASK_STATUS_SECTION_HEADINGS).toEqual({
   to_do:null,styling:"У стилиста",
   creator_work:"У креатора",creator_review:"У креатора",
   design_work:"У дизайнера",design_review:"У дизайнера",
   testing_work:"У тестировщика",completed:null,cancelled:null,
  });
  for(const [status,label] of [
   ["styling","У стилиста"],["creator_work","У креатора"],
   ["creator_review","У креатора"],["design_work","У дизайнера"],
   ["design_review","У дизайнера"],["testing_work","У тестировщика"],
   ["to_do","К выполнению"],["completed","Завершено"],["cancelled","Отменено"],
  ] as const){
   expect(taskStatusTagHeading(status)).toBe(label);
  }
 });
 it("shows only testing statuses for a testing-category request",()=>{
  const groups=statusOptionsByMenuSection(TASK_STATUS_DESTINATIONS,task);
  expect(groups.map(g=>[g.key,g.heading,g.options.length])).toEqual([
   ["to_do",null,1],["styling","У стилиста",2],
   ["creator","У креатора",3],["testing","У тестировщика",2],
   ["completed",null,1],["cancelled",null,1],
  ]);
  expect(groups.some(g=>g.key==="design")).toBe(false);
  expect(groups.flatMap(g=>g.options.map(o=>o.value))).toEqual(
   TASK_STATUS_DESTINATIONS.filter(o=>!["design.queue","design","design_review","design_rework"].includes(o.value))
    .map(o=>o.value));
 });
 it("shows only design statuses for a design-category request",()=>{
  const design={...task,category:{route:"design"}} as Task;
  const groups=statusOptionsByMenuSection(TASK_STATUS_DESTINATIONS,design);
  expect(groups.map(g=>[g.key,g.heading,g.options.length])).toEqual([
   ["to_do",null,1],["styling","У стилиста",2],
   ["creator","У креатора",3],["design","У дизайнера",4],
   ["completed",null,1],["cancelled",null,1],
  ]);
  expect(groups.some(g=>g.key==="testing")).toBe(false);
  expect(groups.find(g=>g.key==="design")?.options.map(o=>o.value))
   .toEqual(["design.queue","design","design_review","design_rework"]);
  expect(groups.flatMap(g=>g.options.map(o=>o.value))).toEqual(
   TASK_STATUS_DESTINATIONS.filter(o=>!["testing.queue","testing"].includes(o.value))
    .map(o=>o.value));
 });
 it("hides both route-specific sections if category route is unavailable",()=>{
  const withoutRoute={...task,category:null} as Task;
  const groups=statusOptionsByMenuSection(TASK_STATUS_DESTINATIONS,withoutRoute);
  expect(groups.some(g=>g.key==="design"||g.key==="testing")).toBe(false);
 });
 it("retains the current status in the menu even if its category route was removed",()=>{
  const current={...task,status:"ready",category:null,workflow_stage_id:"design.queue"} as Task;
  const options=TASK_STATUS_DESTINATIONS.filter(option=>
   ["design.queue","design","testing.queue"].includes(option.value));
  const groups=statusOptionsByMenuSection(options,current);
  expect(groups.flatMap(group=>group.options.map(option=>option.value))).toEqual(["design.queue"]);
 });
 it("shows no redundant headings for intake, completed or cancelled",()=>{
  const groups=statusOptionsByMenuSection(TASK_STATUS_DESTINATIONS,task);
  for(const key of ["to_do","completed","cancelled"]){
   expect(groups.find(group=>group.key===key)?.heading).toBeNull();
  }
 });
 it("omits empty sections without rearranging the remaining choices",()=>{
  const options=TASK_STATUS_DESTINATIONS.filter(option=>
   ["rework","styling.active","cancelled"].includes(option.value));
  const groups=statusOptionsByMenuSection(options,task);
  expect(groups.map(group=>[group.key,group.heading])).toEqual([
   ["styling","У стилиста"],["creator","У креатора"],["cancelled",null],
  ]);
  expect(groups.flatMap(group=>group.options.map(option=>option.value)))
   .toEqual(["styling.active","rework","cancelled"]);
 });
});
