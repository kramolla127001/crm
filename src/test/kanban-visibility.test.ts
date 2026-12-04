import {describe,expect,it} from "vitest";
import {TASK_STATUSES} from "@/lib/types";
import {KANBAN_STATUS_ORDER,CLOSED_KANBAN_CARD_LIMIT,visibleKanbanColumnCards} from "@/lib/kanban-visibility";
import {WORKFLOW_COLUMN_IDS,columnsForRole} from "@/lib/workflow-columns";

describe("Kanban presentation without old status restrictions",()=>{
 it("keeps the historic stage ordering for the task activity feed",()=>{
  expect(KANBAN_STATUS_ORDER.slice(0,4)).toEqual(["to_do","stylist","in_progress","review"]);
  expect([...KANBAN_STATUS_ORDER].sort()).toEqual(
   TASK_STATUSES.filter(s=>s!=="rework"&&s!=="design_rework").sort());
 });
 it("uses ONLY new personal IDs for role-specific columns",()=>{
  expect(columnsForRole("stylist",["creator.review","styling.done"]))
   .toEqual(["styling.done","creator.review"]);
  expect(columnsForRole("creator",[])).toEqual([]);
  expect(columnsForRole("superuser",[])).toEqual(WORKFLOW_COLUMN_IDS);
 });
 it("caps completed and cancelled columns by number, without mutating cache",()=>{
  const items=Array.from({length:17},(_,i)=>({id:i,number:100+i}));
  const snapshot=[...items];
  expect(CLOSED_KANBAN_CARD_LIMIT).toBe(15);
  for(const status of ["completed","cancelled"] as const){
   expect(visibleKanbanColumnCards(items,status).map(item=>item.number))
    .toEqual(Array.from({length:15},(_,i)=>116-i));
  }
  expect(items).toEqual(snapshot);
  for(const status of ["to_do","ready","review","testing","in_progress"] as const){
   expect(visibleKanbanColumnCards(items,status)).toEqual(items);
  }
 });
});
