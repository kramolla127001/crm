import {describe,expect,it,vi} from "vitest";
import {QueryClient} from "@tanstack/react-query";
import {evictDeletedTaskFromKanban} from "@/lib/task-deletion-cache";
import {qk,type PhaseArchiveSummary} from "@/lib/api";
import type {Task} from "@/lib/types";

const row=(taskId:string,runId:string):PhaseArchiveSummary=>({
 run_id:runId,task_id:taskId,phase:"styling",iteration:1,
 assignee_id:"stylist",captured_at:"2026-11-29T10:00:00Z",
 number:taskId==="deleted"?5:6,ld_article:"LD",priority:"Medium",category_id:"category",
});
function setup(){
 const qc=new QueryClient({defaultOptions:{queries:{retry:false}}});
 qc.setQueryData<Task[]>(qk.tasks,[
  {id:"deleted",number:5,status:"stylist"} as Task,
  {id:"keep",number:6,status:"stylist"} as Task,
 ]);
 qc.setQueryData(["phase_archives","stylist"],[
  row("deleted","old-stylist"),row("keep","keep-stylist"),
 ]);
 qc.setQueryData(["phase_archives","manager"],[
  row("deleted","old-stylist"),row("deleted","old-creator"),row("keep","keep-creator"),
 ]);
 qc.setQueryData(["phase_archive","stylist-permissions","old-stylist"],{task_id:"deleted"});
 qc.setQueryData(["phase_archive","manager-permissions","old-creator"],{task_id:"deleted"});
 qc.setQueryData(["phase_archive","manager-permissions","keep-creator"],{task_id:"keep"});
 qc.setQueryData(qk.task("deleted"),{id:"deleted"});
 qc.setQueryData(qk.taskPart("deleted","activity"),[]);
 qc.setQueryData(qk.task("keep"),{id:"keep"});
 qc.setQueryData(["analytics","month"],{total:2});
 return qc;
}
describe("Permanent deletion clears all Kanban archive projections",()=>{
 it("removes the task and all its Done snapshots across user-scoped caches",async()=>{
  const qc=setup();
  await evictDeletedTaskFromKanban(qc,"deleted");
  expect(qc.getQueryData<Task[]>(qk.tasks)?.map(t=>t.id)).toEqual(["keep"]);
  expect(qc.getQueryData<PhaseArchiveSummary[]>(["phase_archives","stylist"])?.map(a=>a.run_id))
   .toEqual(["keep-stylist"]);
  expect(qc.getQueryData<PhaseArchiveSummary[]>(["phase_archives","manager"])?.map(a=>a.run_id))
   .toEqual(["keep-creator"]);
  expect(qc.getQueryData(["phase_archive","stylist-permissions","old-stylist"])).toBeUndefined();
  expect(qc.getQueryData(["phase_archive","manager-permissions","old-creator"])).toBeUndefined();
  expect(qc.getQueryData(["phase_archive","manager-permissions","keep-creator"]))
   .toEqual({task_id:"keep"});
  expect(qc.getQueryData(qk.task("deleted"))).toBeUndefined();
  expect(qc.getQueryData(qk.taskPart("deleted","activity"))).toBeUndefined();
  expect(qc.getQueryData(qk.task("keep"))).toEqual({id:"keep"});
  qc.clear();
 });
 it("invalidates the server-authorized task, Done and analytics lists",async()=>{
  const qc=setup();
  const spy=vi.spyOn(qc,"invalidateQueries");
  await evictDeletedTaskFromKanban(qc,"deleted");
  expect(spy).toHaveBeenCalledWith({queryKey:qk.tasks});
  expect(spy).toHaveBeenCalledWith({queryKey:["phase_archives"]});
  expect(spy).toHaveBeenCalledWith({queryKey:["analytics"]});
  qc.clear();
 });
 it("handles a missing or already-removed snapshot without losing other records",async()=>{
  const qc=setup();
  await evictDeletedTaskFromKanban(qc,"deleted");
  await evictDeletedTaskFromKanban(qc,"deleted");
  expect(qc.getQueryData<PhaseArchiveSummary[]>(["phase_archives","manager"])?.map(a=>a.task_id))
   .toEqual(["keep"]);
  qc.clear();
 });
});