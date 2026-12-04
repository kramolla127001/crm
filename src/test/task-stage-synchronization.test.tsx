// @vitest-environment jsdom
import {afterEach,describe,expect,it} from "vitest";
import {cleanup,fireEvent,render,within} from "@testing-library/react";
import {TaskActivityFeed} from "@/components/tasks/detail/task-activity-feed";
import {buildTaskActivity} from "@/lib/task-activity";
import {unifiedReviewStages,unifiedReviewStatus} from "@/lib/unified-review";
import {confirmedTaskStage,taskStageFeedKey} from "@/lib/task-stage-synchronization";
import type {Task,TaskActivityRecord,TaskStatus,Profile} from "@/lib/types";

afterEach(cleanup);

const started="2026-11-20T08:00:00Z";
const profiles=new Map<string,Profile>();
const base={
 id:"task-42",number:42,status:"stylist",workflow_stage_id:"styling.queue",
 version:3,updated_at:started,created_at:started,
 category:{name:"Пример воронки",route:"design"},
} as Task;
const events:TaskActivityRecord[]=[
 {id:"1",task_id:base.id,actor_id:"employee",action:"create",
  created_at:started,details:null},
 {id:"2",task_id:base.id,actor_id:"employee",action:"route_styling",
  created_at:"2026-11-20T09:00:00Z",
  details:{before:{status:"to_do"},after:{status:"stylist"}}},
];
const show=(task:Task,activity:readonly TaskActivityRecord[])=>{
 const stages=unifiedReviewStages(buildTaskActivity(activity,[],task.status,task.created_at));
 return <TaskActivityFeed
  key={taskStageFeedKey(task,stages[0]?.id)}
  stages={stages} profiles={profiles}/>;
};

describe("In-modal workflow status changes",()=>{
 it("opens the confirmed destination immediately while the activity query is stale",()=>{
  const {container,rerender}=render(show(base,events));
  const oldStage=[...container.querySelectorAll("details")]
   .find(stage=>stage.id!=="current-task-stage")!;
  fireEvent.click(oldStage.querySelector("summary")!);
  expect([...container.querySelectorAll("details")].filter(stage=>stage.open)).toHaveLength(2);

  // The sidebar status action committed successfully. Only the task-command
  // response is available; the independently fetched activity is still old.
  const newTask=confirmedTaskStage(base,{
   ...base,status:"in_progress",workflow_stage_id:"creator.active",version:4,
   updated_at:"2026-11-20T10:00:00Z",
  },base.id)!;
  rerender(show(newTask,events));
  let open=[...container.querySelectorAll("details")].filter(stage=>stage.open);
  expect(open).toHaveLength(1);
  expect(open[0]).toHaveAttribute("id","current-task-stage");
  expect(within(open[0]!).getByText("В работе")).toBeInTheDocument();

  // The later activity refetch replaces the temporary current visit with
  // the recorded one, without reopening older stages.
  const updated:TaskActivityRecord[]=[...events,{
   id:"3",task_id:base.id,actor_id:"employee",action:"finish_stylist",
   created_at:"2026-11-20T10:00:00Z",
   details:{before:{status:"stylist"},after:{status:"in_progress"}},
  }];
  rerender(show(newTask,updated));
  open=[...container.querySelectorAll("details")].filter(stage=>stage.open);
  expect(open).toHaveLength(1);
  expect(open[0]).toHaveAttribute("id","current-task-stage");
  expect(within(open[0]!).getByText("В работе")).toBeInTheDocument();
 });

 it("opens exactly one destination stage for all workflow statuses even with stale history",()=>{
  const destinations:TaskStatus[]=[
   "to_do","stylist","in_progress","review","rework","ready",
   "testing","design","design_review","design_rework","completed","cancelled",
  ];
  for(const destination of destinations){
   const newTask=confirmedTaskStage(base,{
    ...base,status:destination,workflow_stage_id:"stage-"+destination,version:4,
   },base.id)!;
   const stages=unifiedReviewStages(buildTaskActivity(events,[],newTask.status,newTask.created_at));
   expect(stages[0]?.status,destination).toBe(unifiedReviewStatus(destination));
   const {container,unmount}=render(show(newTask,events));
   const active=container.querySelector<HTMLDetailsElement>("details#current-task-stage");
   expect(active?.open,destination).toBe(true);
   expect([...container.querySelectorAll("details")].filter(el=>el.open),destination).toHaveLength(1);
   unmount();
  }
 });

 it("collapses manually opened history after an in-place styling substage switch",()=>{
  const {container,rerender}=render(show(base,events));
  const old=[...container.querySelectorAll("details")]
   .find(stage=>stage.id!=="current-task-stage")!;
  fireEvent.click(old.querySelector("summary")!);
  expect(old.open).toBe(true);
  const moved=confirmedTaskStage(base,{
   ...base,workflow_stage_id:"styling.active",version:4,
  },base.id)!;
  expect(taskStageFeedKey(moved,"same-visit")).not.toBe(taskStageFeedKey(base,"same-visit"));
  rerender(show(moved,events));
  expect([...container.querySelectorAll("details")].filter(el=>el.open)).toHaveLength(1);
  expect(container.querySelector<HTMLDetailsElement>("details#current-task-stage")?.open).toBe(true);
 });

 it("rejects stale or unrelated action responses without affecting the current task",()=>{
  const wrong=confirmedTaskStage(base,{...base,id:"another-task",version:40,status:"review"},base.id);
  expect(wrong).toBe(base);
  const stale=confirmedTaskStage(base,{...base,status:"review",version:2},base.id);
  expect(stale).toBe(base);
  expect(confirmedTaskStage(base,undefined,base.id)).toBe(base);
  const accepted=confirmedTaskStage(base,{
   ...base,status:"review",workflow_stage_id:"creator.review",version:4,
  },base.id)!;
  expect(accepted).toMatchObject({status:"review",workflow_stage_id:"creator.review",version:4});
  expect(accepted.category).toBe(base.category);
 });
});
