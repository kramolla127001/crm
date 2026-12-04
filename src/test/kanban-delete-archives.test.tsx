// @vitest-environment jsdom
import type {ReactNode} from "react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {act,cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {QueryClient,QueryClientProvider,useQuery} from "@tanstack/react-query";
import {KanbanBoard} from "@/components/tasks/kanban-board";
import {qk,type PhaseArchiveSummary} from "@/lib/api";
import type {Task,Profile} from "@/lib/types";

const mocks=vi.hoisted(()=>({deleteTask:vi.fn(),success:vi.fn(),error:vi.fn()}));
vi.mock("@/lib/api",async importOriginal=>{
 const actual=await importOriginal<typeof import("@/lib/api")>();
 return {...actual,permanentlyDeleteTask:mocks.deleteTask};
});
vi.mock("@/lib/toast",()=>({toast:{success:mocks.success,error:mocks.error}}));
vi.mock("@tanstack/react-router",()=>({
 Link:({children,...props}:{children:ReactNode;[key:string]:unknown})=>
  <a href="#" aria-label={props["aria-label"] as string}>{children}</a>,
}));
// Trigger the real board's onDelete handler without navigating Radix menus.
vi.mock("@/components/tasks/task-card-menu",()=>({
 TaskCardMenu:({task,onDelete}:{task:Task;onDelete:(task:Task)=>Promise<void>})=>
  <button type="button" onClick={()=>{void onDelete(task).catch(()=>{});}}
   aria-label={`Удалить заявку №${task.number}`}>Удалить</button>,
}));
vi.mock("@/components/tasks/phase-archive-dialog",()=>({
 PhaseArchiveDialog:({archive}:{archive:PhaseArchiveSummary|null})=>
  archive?<div role="dialog" aria-label="Просмотр архива">
   {archive.run_id}
  </div>:null,
}));

const actor={id:"admin",role:"superuser",active:true,full_name:"Администратор"} as Profile;
const removedTask={id:"deleted",number:17,ld_article:"LD-17",priority:"Medium",
 status:"to_do",created_at:"2026-11-29T10:00:00Z",current_cycle:1,
 category:{name:"Тест"},created_by:"admin",
} as Task;
const otherTask={...removedTask,id:"other",number:18,ld_article:"LD-18"};
const archive=(id:string,runId:string,number:number):PhaseArchiveSummary=>({
 run_id:runId,task_id:id,phase:"styling",iteration:1,
 assignee_id:"admin",captured_at:"2026-11-29T11:00:00Z",
 number,ld_article:`LD-${number}`,priority:"Medium",category_id:"category",
});
const cachedArchives=[
 archive("deleted","deleted-stylist-1",17),
 archive("deleted","deleted-stylist-2",17),
 archive("other","other-stylist",18),
];
afterEach(()=>{cleanup();mocks.deleteTask.mockReset();mocks.success.mockClear();mocks.error.mockClear();});

function setup(){
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 let serverDeleted=false;
 client.setQueryData(qk.tasks,[removedTask,otherTask]);
 client.setQueryData(["phase_archives","admin"],cachedArchives);
 client.setQueryData(["phase_archive","admin","deleted-stylist-1"],{task_id:"deleted"});
 function ConnectedBoard(){
  const {data:tasks=[]}=useQuery({
   queryKey:qk.tasks,queryFn:async()=>serverDeleted?[otherTask]:[removedTask,otherTask],
   staleTime:Infinity,
  });
  const {data:archives=[]}=useQuery({
   queryKey:["phase_archives","admin"],
   queryFn:async()=>serverDeleted?[cachedArchives[2]!]:cachedArchives,
   staleTime:Infinity,
  });
  return <KanbanBoard tasks={tasks} archives={archives}
   columns={["intake.todo","styling.done"]} me={actor}
   onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>;
 }
 render(<QueryClientProvider client={client}><ConnectedBoard/></QueryClientProvider>);
 return {client,deleteOnServer:()=>{serverDeleted=true;}};
}
describe("Kanban deletion immediately removes orphaned Done snapshots",()=>{
 it("removes every snapshot of the deleted task without page reload or access-error dialog",async()=>{
  const {client,deleteOnServer}=setup();
  expect(screen.getAllByRole("button",{name:/Архив заявки №17/})).toHaveLength(2);
  expect(screen.getByRole("button",{name:/Архив заявки №18/})).toBeInTheDocument();
  mocks.deleteTask.mockImplementation(async()=>{deleteOnServer();return {id:"deleted",number:17};});
  fireEvent.click(screen.getByRole("button",{name:"Удалить заявку №17"}));
  await waitFor(()=>expect(mocks.deleteTask).toHaveBeenCalledWith("deleted"));
  await waitFor(()=>expect(screen.queryByRole("button",{name:/Архив заявки №17/})).not.toBeInTheDocument());
  expect(screen.queryByRole("link",{name:/Заявка №17/})).not.toBeInTheDocument();
  expect(screen.getByRole("button",{name:/Архив заявки №18/})).toBeInTheDocument();
  expect(client.getQueryData<PhaseArchiveSummary[]>(["phase_archives","admin"])?.map(x=>x.run_id))
   .toEqual(["other-stylist"]);
  expect(client.getQueryData(["phase_archive","admin","deleted-stylist-1"])).toBeUndefined();
  expect(mocks.success).toHaveBeenCalledWith("Заявка №17 удалена безвозвратно");
  client.clear();
 });
 it("closes an already-open Done snapshot when its task disappears on refresh",async()=>{
  const {client}=setup();
  fireEvent.click(screen.getAllByRole("button",{name:/Архив заявки №17/})[0]!);
  expect(screen.getByRole("dialog",{name:"Просмотр архива"})).toHaveTextContent("deleted-stylist-1");
  act(()=>{
   client.setQueryData<PhaseArchiveSummary[]>(["phase_archives","admin"],
    current=>current?.filter(a=>a.task_id!=="deleted"));
  });
  await waitFor(()=>
   expect(screen.queryByRole("dialog",{name:"Просмотр архива"})).not.toBeInTheDocument());
  expect(screen.getByRole("button",{name:/Архив заявки №18/})).toBeInTheDocument();
  client.clear();
 });
 it("does not hide any task or snapshot when deletion is rejected",async()=>{
  const {client}=setup();
  mocks.deleteTask.mockRejectedValueOnce(new Error("Нет прав на удаление"));
  fireEvent.click(screen.getByRole("button",{name:"Удалить заявку №17"}));
  await waitFor(()=>expect(mocks.error).toHaveBeenCalled());
  expect(screen.getAllByRole("button",{name:/Архив заявки №17/})).toHaveLength(2);
  expect(screen.getByRole("link",{name:/Заявка №17/})).toBeInTheDocument();
  expect(client.getQueryData<PhaseArchiveSummary[]>(["phase_archives","admin"]))
   .toHaveLength(3);
  client.clear();
 });
});
