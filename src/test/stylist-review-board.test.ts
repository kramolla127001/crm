import {describe,expect,it} from "vitest";
import {stylistSharedReviewBoardTasks} from "@/lib/stylist-review-board";
import {applyFilters} from "@/lib/filters";
import {filterTasksByReadPermissions} from "@/lib/task-read-access";
import type {Task,Profile} from "@/lib/types";

const stylist={id:"stylist-1",role:"stylist",active:true,
 permissions:["tasks.view_details","tasks.view_own"]} as Profile;
const tasks=[
 {id:"my-queue",number:5,status:"stylist",stylist_id:stylist.id,created_by:"manager"},
 {id:"review-other",number:4,status:"review",stylist_id:"other",creator_id:"c1",created_by:"manager"},
 {id:"rework-other",number:3,status:"rework",stylist_id:"other",creator_id:"c2",created_by:"manager"},
 {id:"review-mine",number:2,status:"review",stylist_id:stylist.id,creator_id:"c3",created_by:"manager"},
 {id:"creator-work",number:1,status:"in_progress",creator_id:"other",created_by:"manager"},
] as Task[];
const allowed=filterTasksByReadPermissions(tasks,stylist,["styling.active","creator.review"]);

describe("Stylist Kanban shared review under Мои",()=>{
 it("shows all review/rework while other columns remain limited to own work",()=>{
  const filters={scope:"mine" as const};
  const mine=applyFilters(allowed,filters,stylist.id);
  expect(mine.map(x=>x.id)).toEqual(["my-queue","review-mine"]);
  const board=stylistSharedReviewBoardTasks(allowed,mine,stylist,["styling.active","creator.review"],filters);
  expect(board.map(x=>x.id)).toEqual(["my-queue","review-other","rework-other","review-mine"]);
 });
 it("respects other search criteria and keeps the table's Мои filtering intact",()=>{
  const filters={scope:"mine" as const,number:"4"};
  const mine=applyFilters(allowed,filters,stylist.id);
  expect(mine).toEqual([]);
  expect(stylistSharedReviewBoardTasks(allowed,mine,stylist,["creator.review"],filters)
   .map(x=>x.id)).toEqual(["review-other"]);
  expect(stylistSharedReviewBoardTasks(allowed,mine,stylist,["creator.review"],
   {...filters,number:"missing"})).toEqual([]);
 });
 it("does not bypass role visibility, configured columns or quick mode",()=>{
  const filters={scope:"mine" as const};
  const mine=applyFilters(allowed,filters,stylist.id);
  expect(stylistSharedReviewBoardTasks(allowed,mine,stylist,["styling.active"],filters))
   .toEqual(mine);
  expect(stylistSharedReviewBoardTasks(allowed,mine,{...stylist,role:"creator"} as Profile,
   ["creator.review"],filters)).toEqual(mine);
  expect(stylistSharedReviewBoardTasks(allowed,mine,stylist,["creator.review"],
   {...filters,quick:"myTurn"})).toEqual(mine);
 });
});
