import {describe,expect,it} from "vitest";
import {applyFilters} from "@/lib/filters";
import {mainStatusForTask,liveColumnsForTask,tasksForWorkflowColumn} from "@/lib/workflow-columns";
import type {Task,TaskStatus} from "@/lib/types";

const mk=(id:string,status:TaskStatus,route:"design"|"testing"="testing",stage?:string):Task=>({
 id,number:1,status,category:{route},created_by:"manager",
 stylist_id:null,creator_id:null,designer_id:null,
 ...(stage?{workflow_stage_id:stage}:{}),
} as Task);
const tasks=[
 mk("todo","to_do"),
 mk("stylist-queued","stylist","testing","styling.queue"),
 mk("stylist-active","stylist","testing","styling.active"),
 mk("creator","in_progress"),
 mk("creator-review","review"),
 mk("creator-rework","rework"),
 mk("design-queued","ready","design"),
 mk("design-active","design","design"),
 mk("design-review","design_review","design"),
 mk("design-rework","design_rework","design"),
 mk("test-queued","ready","testing"),
 mk("test-active","testing"),
 mk("completed","completed"),
 mk("cancelled","cancelled"),
];
describe("Nine main CRM statuses",()=>{
 it("filters parent review statuses across both internal review and rework",()=>{
  expect(applyFilters(tasks,{scope:"all",status:"creator_review"},"manager").map(t=>t.id))
   .toEqual(["creator-review","creator-rework"]);
  expect(applyFilters(tasks,{scope:"all",status:"design_review"},"manager").map(t=>t.id))
   .toEqual(["design-review","design-rework"]);
 });
 it("treats departmental queues and work as the same main status",()=>{
  for(const [parent,ids] of [
   ["styling",["stylist-queued","stylist-active"]],
   ["design_work",["design-queued","design-active"]],
   ["testing_work",["test-queued","test-active"]],
  ] as const){
   expect(applyFilters(tasks,{scope:"all",status:parent},"manager").map(t=>t.id))
    .toEqual([...ids]);
  }
 });
 it("shows exactly these live tasks in manager summary columns",()=>{
  const expected={
   "manager.styling":["stylist-queued","stylist-active"],
   "manager.creator":["creator","creator-review","creator-rework"],
   "manager.design":["design-queued","design-active","design-review","design-rework"],
   "manager.testing":["test-queued","test-active"],
  } as const;
  for(const [column,ids] of Object.entries(expected)){
   expect(tasksForWorkflowColumn(tasks,column as keyof typeof expected).map(t=>t.id))
    .toEqual([...ids]);
  }
  expect(mainStatusForTask(mk("design", "ready","design"))).toBe("design_work");
  for(const t of tasks.filter(t=>t.status==="completed"||t.status==="cancelled"))
   expect(liveColumnsForTask(t).some(id=>id.startsWith("manager."))).toBe(false);
 });
 it("keeps done snapshots separate from current task rows",()=>{
  for(const column of ["styling.done","creator.done","design.done","testing.done"] as const)
   expect(tasksForWorkflowColumn(tasks,column)).toEqual([]);
 });
});
