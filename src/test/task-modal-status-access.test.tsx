// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,renderHook} from "@testing-library/react";
import {
 canRemainInTaskModalStage,useCloseTaskModalOnStatusAccessLoss,
} from "@/hooks/use-task-modal-status-access";
import {LocalApiError} from "@/lib/local-client";
import {confirmedTaskStage} from "@/lib/task-stage-synchronization";
import type {Profile,Task} from "@/lib/types";
import type {WorkflowColumnId} from "@/lib/workflow-columns";

afterEach(cleanup);
const stylist:Profile={id:"stylist-1",role:"stylist",active:true,
 permissions:["tasks.view_own","tasks.view_details"],full_name:"Стилист",
 telegram:null};
const manager:Profile={...stylist,id:"manager-1",role:"sales_manager"};
const stylistColumns:WorkflowColumnId[]=[
 "styling.queue","styling.active","styling.done","creator.review","global.cancelled",
];
const task=(status:Task["status"],stage:string,props:Partial<Task>={}):Task=>({
 id:"task-1",number:17,status,workflow_stage_id:stage,
 category:{id:"category",route:"testing"} as NonNullable<Task["category"]>,
 created_by:"manager-1",manager_id:"manager-1",secondary_manager_id:null,
 stylist_id:"stylist-1",creator_id:"creator-1",designer_id:null,
 ...props,
} as Task);
type Args=Parameters<typeof useCloseTaskModalOnStatusAccessLoss>[0];
function open(onClose=vi.fn(),taskValue=task("stylist","styling.active"),
 viewer:Profile=stylist,columns:WorkflowColumnId[]=stylistColumns):Args{
 return {
  taskId:taskValue.id,onClose,currentTask:taskValue,viewer,
  configuredColumns:columns,roleColumnsReady:true,
 };
}

describe("Task modal closes after transferring into an inaccessible workflow stage",()=>{
 it("closes after stylist finishes work and hands to creator, despite tasks.view_own",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  expect(onClose).not.toHaveBeenCalled();
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  expect(onClose).toHaveBeenCalledOnce();
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("closes on the immediately committed task-row result, before refetch",()=>{
  const onClose=vi.fn();
  const initialTask=task("stylist","styling.active",{
   version:8,updated_at:"2026-11-30T09:15:00Z",
  });
  const initial=open(onClose,initialTask);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  // useTaskAction writes this confirmed stage into qk.task on success.
  const committed=confirmedTaskStage(initialTask,{
   ...initialTask,status:"in_progress",workflow_stage_id:"creator.active",
   version:9,updated_at:"2026-11-30T09:16:00Z",
  },initialTask.id);
  expect(committed?.status).toBe("in_progress");
  if (!committed) throw new Error("Expected committed task");
  rerender({...initial,currentTask:committed});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("does not close on initial opening of an otherwise server-authorized old task",()=>{
  const onClose=vi.fn();
  renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),{
   initialProps:open(onClose,task("in_progress","creator.active")),
  });
  expect(onClose).not.toHaveBeenCalled();
 });
 it("does not close after transfer into a stage included in the user's columns",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  // Stylist has creator.review as a separate part of the approval workflow.
  rerender({...initial,currentTask:task("review","creator.review")});
  expect(onClose).not.toHaveBeenCalled();
 });
 it("handles queue to active within the same status through workflow_stage_id",()=>{
  const onClose=vi.fn(),initial=open(onClose,task("stylist","styling.queue"),
   stylist,["styling.queue"]);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("stylist","styling.active")});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("preserves modal for managers with the corresponding aggregate stage",()=>{
  const onClose=vi.fn(),initial=open(onClose,task("stylist","styling.active"),
   manager,["manager.styling","manager.creator"]);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  expect(onClose).not.toHaveBeenCalled();
 });
 it("closes for ordinary roles even when legacy tasks.view_all is granted",()=>{
  const onClose=vi.fn(),viewer={...stylist,permissions:["tasks.view_all"]};
  const initial=open(onClose,task("stylist","styling.active"),viewer,["styling.active"]);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("waits until role column metadata loads before evaluating a handoff",()=>{
  const onClose=vi.fn(),initial={...open(onClose),roleColumnsReady:false};
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  expect(onClose).not.toHaveBeenCalled();
  rerender({...initial,currentTask:task("in_progress","creator.active"),
   roleColumnsReady:true});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("does not close if a new stage becomes allowed before permissions finish loading",()=>{
  const onClose=vi.fn(),initial={...open(onClose),roleColumnsReady:false};
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  rerender({...initial,currentTask:task("review","creator.review"),roleColumnsReady:true});
  expect(onClose).not.toHaveBeenCalled();
 });
 it("responds to external transitions after task-query refetch, not just local mutation",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("design","design.active")});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("closes on explicit 403/404 and not-found only once",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,queryError:new LocalApiError("Нет доступа",403)});
  rerender({...initial,queryError:new LocalApiError("Нет доступа",404),notFound:true});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("does not close on transient server errors",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,queryError:new LocalApiError("Сервис временно недоступен",503)});
  expect(onClose).not.toHaveBeenCalled();
 });
 it("closes when task is deleted or not found",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,notFound:true});
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("resets transition tracking and close lock on navigating to another task",()=>{
  const onClose=vi.fn(),initial=open(onClose);
  const {rerender}=renderHook((args:Args)=>useCloseTaskModalOnStatusAccessLoss(args),
   {initialProps:initial});
  rerender({...initial,currentTask:task("in_progress","creator.active")});
  const second=task("stylist","styling.active",{id:"task-2"});
  rerender({...initial,taskId:"task-2",currentTask:second});
  rerender({...initial,taskId:"task-2",currentTask:task("in_progress","creator.active",{id:"task-2"})});
  expect(onClose).toHaveBeenCalledTimes(2);
 });
});

describe("Workflow stage eligibility used by the modal",()=>{
 it("does not treat a previous stylist assignment as creator-stage permission",()=>{
  expect(canRemainInTaskModalStage(task("in_progress","creator.active"),stylist,stylistColumns)).toBe(false);
  expect(canRemainInTaskModalStage(task("review","creator.review"),stylist,stylistColumns)).toBe(true);
 });
 it("keeps real manager aggregate views, direct columns and superuser access",()=>{
  expect(canRemainInTaskModalStage(task("in_progress","creator.active"),manager,["manager.creator"])).toBe(true);
  expect(canRemainInTaskModalStage(task("in_progress","creator.active"),manager,["creator.active"])).toBe(true);
  expect(canRemainInTaskModalStage(task("in_progress","creator.active"),manager,["manager.styling"])).toBe(false);
  expect(canRemainInTaskModalStage(task("completed","global.completed"),
   {...stylist,role:"superuser"},[])).toBe(true);
 });
 it("honors role-column grants on a custom role and rejects inactive users",()=>{
  const custom={...stylist,role:"custom_stylist",id:"custom-1"};
  expect(canRemainInTaskModalStage(task("design","design.active"),custom,["design.active"])).toBe(true);
  expect(canRemainInTaskModalStage(task("design","design.active"),custom,["styling.active"])).toBe(false);
  expect(canRemainInTaskModalStage(task("design","design.active"),{...custom,active:false},["design.active"])).toBe(false);
 });
});
