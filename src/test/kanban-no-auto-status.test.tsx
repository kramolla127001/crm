// @vitest-environment jsdom
import type {ReactNode,DragEventHandler} from "react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {KanbanBoard} from "@/components/tasks/kanban-board";
import type {Profile,Task,TaskStatus} from "@/lib/types";
import type {WorkflowColumnId} from "@/lib/workflow-columns";

const legacyColumns:Record<TaskStatus,WorkflowColumnId>={
 to_do:"intake.todo",stylist:"styling.queue",in_progress:"creator.active",
 review:"creator.review",rework:"creator.review",ready:"testing.queue",
 testing:"testing.active",design:"design.active",
 design_review:"design.review",design_rework:"design.review",
 completed:"global.completed",cancelled:"global.cancelled",
};
const asColumns=(statuses:readonly TaskStatus[]):WorkflowColumnId[] =>
 [...new Set(statuses.map(status=>legacyColumns[status]))];

const runTaskActionMock=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/api",()=>({
 qk:{tasks:["tasks"],categories:["categories"],task:(id:string)=>["task",id],taskPart:(id:string,part:string)=>["task",id,part]},
 runTaskAction:runTaskActionMock,
 permanentlyDeleteTask:vi.fn(),
}));
vi.mock("@/lib/toast",()=>({toast:{success:vi.fn(),error:vi.fn()}}));

// Keep the test focused on the board rather than the router or delete menu.
vi.mock("@tanstack/react-router",()=>({
 Link:({children,draggable,onDragStart,onDragEnd,...props}:{
  children:ReactNode;draggable?:boolean;
  onDragStart?:DragEventHandler<HTMLAnchorElement>;
  onDragEnd?:DragEventHandler<HTMLAnchorElement>;
  "aria-label"?:string;title?:string;className?:string;
 })=><a href="#" draggable={draggable} onDragStart={onDragStart} onDragEnd={onDragEnd}
  aria-label={props["aria-label"]} title={props.title} className={props.className}>{children}</a>,
}));
vi.mock("@/components/tasks/task-card-menu",()=>({TaskCardMenu:()=>null}));
afterEach(()=>{cleanup();runTaskActionMock.mockReset();});

const actor={
 id:"creator",role:"creator",active:true,full_name:"Креатор",
 permissions:["tasks.claim"],telegram:null,
} as Profile;
const task={
 id:"task-1",number:18,ld_article:"LD-18",priority:"Medium",
 status:"to_do",created_by:"manager",creator_id:"creator",
 created_at:"2026-11-20T09:00:00Z",deadline_at:null,
 category:{name:"Категория"},current_cycle:0,
} as Task;

describe("Task marker on Kanban cards",()=>{
 it("shows the flag with the stored reason and preserves the card link",()=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  const marked={...task,is_flagged:true,flag_reason:"Требуется проверить изображения"};
  render(<QueryClientProvider client={client}>
   <KanbanBoard tasks={[marked]} columns={asColumns(["to_do"])} archives={[]} me={actor}
    onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  const flag=screen.getByRole("img",{name:"Заявка отмечена: Требуется проверить изображения"});
  expect(flag).toHaveAttribute("title","Требуется проверить изображения");
  expect(screen.getByRole("link",{name:/Заявка №18/})).toContainElement(flag);
 });
 it("does not render a phantom flag for an unmarked task",()=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
   <KanbanBoard tasks={[task]} columns={asColumns(["to_do"])} archives={[]} me={actor}
    onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  expect(screen.queryByRole("img",{name:/Заявка отмечена/})).not.toBeInTheDocument();
 });
});

describe("Archived Done Kanban cards",()=>{
 it("renders the same task-card structure but without drag or editing actions",()=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  client.setQueryData(["categories"],[{id:"cat-1",name:"Название категории"}]);
  render(<QueryClientProvider client={client}>
   <KanbanBoard tasks={[]} columns={["styling.done"]} archives={[{
    run_id:"run-1",task_id:"old-task",phase:"styling",iteration:2,
    assignee_id:"stylist-1",captured_at:"2026-11-20T12:00:00Z",
    number:51,ld_article:"LD-51",priority:"High",category_id:"cat-1",
   }]} me={actor}
    profiles={[{...actor,id:"stylist-1",full_name:"Стилист",role:"stylist"}]}
    onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  const archiveCard=screen.getByRole("button",{name:/Архив заявки №51/});
  expect(archiveCard).toHaveTextContent("LD-51");
  expect(archiveCard).toHaveTextContent("Название категории");
  expect(archiveCard).toHaveTextContent("У стилиста · Готово");
  expect(archiveCard).toHaveTextContent("Только просмотр");
  expect(archiveCard).toHaveAttribute("draggable","false");
  fireEvent.dragStart(archiveCard);
  expect(runTaskActionMock).not.toHaveBeenCalled();
  expect(screen.queryByRole("button",{name:/Удалить заявку|Изменить заявку/})).not.toBeInTheDocument();
 });
});

describe("Kanban drag and drop status changes",()=>{
 const setup=(items:Task[],statuses:TaskStatus[],me=actor,onRequestTransition=vi.fn())=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  client.setQueryData(["tasks"],items);
  render(<QueryClientProvider client={client}>
   <KanbanBoard tasks={items} columns={asColumns(statuses)} archives={[]} me={me}
    onViewColumnAsTable={vi.fn()} onRequestTransition={onRequestTransition}/>
  </QueryClientProvider>);
  return {client,onRequestTransition};
 };
 const drag=(number:number,destination:string)=>{
  // A live task can appear in its personal column and managerial summary.
  const link=screen.getAllByRole("link",{name:new RegExp("Заявка №"+number+":")})[0]!;
  const column=screen.getByRole("heading",{name:destination}).closest("section")!;
  const dataTransfer={setData:vi.fn(),effectAllowed:"none",dropEffect:"none"};
  fireEvent.dragStart(link,{dataTransfer});
  fireEvent.dragOver(column,{dataTransfer});
  fireEvent.drop(column,{dataTransfer});
  return {link,column,dataTransfer};
 };
 it("allows a creator to drop into У креатора and start В работе",async()=>{
  const fresh={...task,version:3,creator_id:null};
  runTaskActionMock.mockResolvedValueOnce({task:{...fresh,status:"in_progress",creator_id:"creator"}});
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[fresh]} columns={["intake.todo","manager.creator"]} archives={[]}
      me={actor} onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  drag(18,"У креатора");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith("task-1","claim",{advance:true}));
 });
 it("sends a summary Styling drop directly to the unassigned К выполнению queue",async()=>{
  const ongoing={...task,status:"in_progress" as TaskStatus,creator_id:"creator",version:7,current_cycle:0};
  runTaskActionMock.mockResolvedValueOnce({task:{...ongoing,status:"stylist",stylist_id:null,workflow_stage_id:"styling.queue"}});
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  // The actual board is fed by an existing task-list query. Seed that cache
  // so this test exercises the same confirmed-mutation cache update path.
  client.setQueryData(["tasks"],[ongoing]);
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[ongoing]} columns={["manager.styling","creator.active"]}
      archives={[]}
      me={{...actor,permissions:["styling.request","tasks.claim"]}}
      onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  const {column}=drag(18,"У стилиста");
  expect(column).toHaveAttribute("data-column","manager.styling");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith(
    "task-1","route_styling",{expected_version:7}));
  expect(screen.queryByRole("dialog",{name:/стилист/i})).not.toBeInTheDocument();
  await waitFor(()=>expect(client.getQueryData<Task[]>(["tasks"])?.[0]?.workflow_stage_id)
   .toBe("styling.queue"));
  expect(client.getQueryData<Task[]>(["tasks"])?.[0]?.stylist_id).toBeNull();
 });
 it("does not auto-assign any stylist even when several are available",async()=>{
  const ongoing={...task,status:"in_progress" as TaskStatus,creator_id:"creator",version:7,current_cycle:0};
  const stylists=[1,2].map(i=>({...actor,id:`stylist-${i}`,role:"stylist",
    full_name:`Стилист ${i}`,permissions:["styling.finish"]}));
  runTaskActionMock.mockResolvedValueOnce({task:{...ongoing,status:"stylist",stylist_id:null}});
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[ongoing]} columns={["manager.styling","creator.active"]}
      profiles={stylists} archives={[]}
      me={{...actor,permissions:["styling.request","tasks.claim"]}}
      onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  drag(18,"У стилиста");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith(
    "task-1","route_styling",{expected_version:7}));
  expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
 });
 it("lets a manager reset an assigned styling task to the first summary stage",async()=>{
  const current={...task,status:"stylist" as TaskStatus,stylist_id:"stylist-1",
    workflow_stage_id:"styling.active",version:12};
  runTaskActionMock.mockResolvedValueOnce({task:{...current,stylist_id:null,workflow_stage_id:"styling.queue"}});
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[current]} columns={["manager.styling","styling.active","styling.queue"]}
      archives={[]}
      me={{...actor,role:"production_head",permissions:["tasks.assign_stylist"]}}
      onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  drag(18,"У стилиста");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith(
    "task-1","route_styling",{expected_version:12}));
 });
 it("routes a design summary drop to the first design queue via authorized AI approval",async()=>{
  const review={...task,status:"review" as TaskStatus,creator_id:"creator",version:13,
    category:{...task.category!,route:"design" as const}};
  runTaskActionMock.mockResolvedValueOnce({task:{...review,status:"ready",workflow_stage_id:"design.queue"}});
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[review]} columns={["manager.creator","manager.design"]}
      archives={[]}
      me={{...actor,role:"production_head",permissions:["ai.approve"]}}
      onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  drag(18,"У дизайнера");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith(
    "task-1","approve_ai",{}));
 });
 it("routes a testing summary drop to its waiting queue, not to active testing",async()=>{
  const review={...task,status:"review" as TaskStatus,creator_id:"creator",version:13,
    category:{...task.category!,route:"testing" as const}};
  runTaskActionMock.mockResolvedValueOnce({task:{...review,status:"ready",workflow_stage_id:"testing.queue"}});
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[review]} columns={["manager.creator","manager.testing"]}
      archives={[]}
      me={{...actor,role:"production_head",permissions:["ai.approve"]}}
      onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  drag(18,"У тестировщика");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith(
    "task-1","approve_ai",{}));
 });
 it("disallows a summary handoff when category route or workflow grant does not match",()=>{
  const review={...task,status:"review" as TaskStatus,creator_id:"creator",
    category:{...task.category!,route:"design" as const}};
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
    <KanbanBoard tasks={[review]} columns={["manager.creator","manager.design","manager.testing"]}
      archives={[]}
      me={{...actor,role:"sales_manager",permissions:["testing.start"]}}
      onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
  const link=screen.getByRole("link",{name:/Заявка №18/});
  expect(link).toHaveAttribute("draggable","false");
  drag(18,"У тестировщика");
  expect(runTaskActionMock).not.toHaveBeenCalled();
 });
 it("makes authorized cards draggable and runs an immediate workflow command",async()=>{
  runTaskActionMock.mockResolvedValueOnce({task:{...task,status:"in_progress"}});
  const {client}=setup([task],["to_do","in_progress"]);
  const link=screen.getByRole("link",{name:/Заявка №18/});
  expect(link).toHaveAttribute("draggable","true");
  drag(18,"В работе");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith("task-1","claim",{advance:true}));
  await waitFor(()=>expect(client.getQueryData<Task[]>(["tasks"])?.[0]?.status).toBe("in_progress"));
 });
 it("does not permit a drag when the role has no authorized transition",()=>{
  setup([task],["to_do","in_progress"],{...actor,permissions:[]});
  const link=screen.getByRole("link",{name:/Заявка №18/});
  expect(link).toHaveAttribute("draggable","false");
  drag(18,"В работе");
  expect(runTaskActionMock).not.toHaveBeenCalled();
 });
 it("finishes testing by dragging into Completed without opening any form",async()=>{
  const testing={...task,status:"testing" as TaskStatus,testing_notes:"Фотографии проверены"};
  const request=vi.fn();
  runTaskActionMock.mockResolvedValueOnce({task:{...testing,status:"completed"}});
  const {client}=setup([testing],["testing","completed"],
   {...actor,id:"manager",permissions:["testing.finish"]},request);
  drag(18,"Завершено");
  await waitFor(()=>expect(runTaskActionMock)
   .toHaveBeenCalledWith("task-1","finish_test",{used_main:false,notes:"Фотографии проверены"}));
  await waitFor(()=>expect(client.getQueryData<Task[]>(["tasks"])?.[0]?.status)
   .toBe("completed"));
  expect(request).not.toHaveBeenCalled();
 });
 it("requires a reason dialog for normal cancellation drops",()=>{
  const request=vi.fn();
  const source={...task,status:"in_progress" as TaskStatus};
  setup([source],["in_progress","cancelled"],
   {...actor,permissions:["tasks.cancel_all"]},request);
  drag(18,"Отменено");
  expect(request).toHaveBeenCalledWith(source,"cancelled","cancel");
  expect(runTaskActionMock).not.toHaveBeenCalled();
 });
 it("requires a reason dialog for privileged cancellation overrides",()=>{
  const request=vi.fn();
  const source={...task,status:"in_progress" as TaskStatus};
  setup([source],["in_progress","cancelled"],
   {...actor,permissions:["tasks.status_override"]},request);
  drag(18,"Отменено");
  expect(request).toHaveBeenCalledWith(source,"cancelled","change_status");
  expect(runTaskActionMock).not.toHaveBeenCalled();
 });
 it("requires confirmation for a manual override that bypasses stylist review",()=>{
  const review={...task,status:"review" as TaskStatus,stylist_reviewed_cycle:null,
    category:{...task.category!,route:"testing" as const}};
  const request=vi.fn();
  setup([review],["review","ready"],{...actor,permissions:["tasks.status_override"]},request);
  drag(18,"К тестированию");
  expect(request).toHaveBeenCalledWith(review,"ready","change_status");
  expect(runTaskActionMock).not.toHaveBeenCalled();
 });
 it("can resubmit a rework task from its combined review column",async()=>{
  const rework={...task,status:"rework" as TaskStatus};
  runTaskActionMock.mockResolvedValueOnce({task:{...rework,status:"review"}});
  setup([rework],["review"],{...actor,permissions:["ai.submit"]});
  drag(18,"Проверка/Доработка");
  await waitFor(()=>expect(runTaskActionMock).toHaveBeenCalledWith("task-1","submit_ai",{}));
 });
 it("does not accept a foreign drop without a task drag",()=>{
  setup([task],["to_do","in_progress"]);
  const target=screen.getByRole("heading",{name:"В работе"}).closest("section")!;
  fireEvent.drop(target);
  expect(runTaskActionMock).not.toHaveBeenCalled();
 });
});

describe("Closed Kanban column overflow navigation",()=>{
  const makeTasks=(status:TaskStatus,count:number):Task[]=>Array.from({length:count},(_,i)=>({
    ...task,id:`${status}-${i}`,number:100+i,status,
  }));
  const renderBoard=(items:Task[],onViewColumnAsTable=vi.fn())=>{
    const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
    return render(<QueryClientProvider client={client}>
      <KanbanBoard tasks={items} columns={asColumns(["completed","cancelled","in_progress"])} archives={[]}
        me={actor} onViewColumnAsTable={onViewColumnAsTable} onRequestTransition={vi.fn()}/>
    </QueryClientProvider>);
  };

  it("shows only the first 15 cards in each closed column, retaining full counts",()=>{
    const onView=vi.fn();
    renderBoard([
      ...makeTasks("completed",17),
      ...makeTasks("cancelled",16),
      ...makeTasks("in_progress",17),
    ],onView);
    const completed=screen.getByRole("heading",{name:"Завершено"}).closest("section")!;
    const cancelled=screen.getByRole("heading",{name:"Отменено"}).closest("section")!;
    const work=screen.getByRole("heading",{name:"В работе"}).closest("section")!;
    const completedLinks=within(completed).getAllByRole("link");
    const cancelledLinks=within(cancelled).getAllByRole("link");
    expect(completedLinks).toHaveLength(15);
    expect(cancelledLinks).toHaveLength(15);
    expect(within(work).getAllByRole("link")).toHaveLength(17);
    expect(completedLinks.map(link=>link.getAttribute("aria-label"))).toEqual(
      Array.from({length:15},(_,i)=>expect.stringContaining(`Заявка №${116-i}:`))
    );
    expect(cancelledLinks.map(link=>link.getAttribute("aria-label"))).toEqual(
      Array.from({length:15},(_,i)=>expect.stringContaining(`Заявка №${115-i}:`))
    );
    expect(within(completed).getByText("Показано 15 из 17")).toBeInTheDocument();
    expect(within(cancelled).getByText("Показано 15 из 16")).toBeInTheDocument();
    expect(within(completed).getByTitle("Все 17 заявок в таблице")).toBeInTheDocument();
    expect(within(cancelled).getByTitle("Все 16 заявок в таблице")).toBeInTheDocument();
    expect(within(work).queryByRole("button",{name:/Показать все/})).not.toBeInTheDocument();

    fireEvent.click(within(completed).getByRole("button",{name:/Показать все 17 заявок/}));
    expect(onView).toHaveBeenCalledWith("completed");
    fireEvent.click(within(cancelled).getByRole("button",{name:/Показать все 16 заявок/}));
    expect(onView).toHaveBeenCalledWith("cancelled");
    expect(onView).toHaveBeenCalledTimes(2);
  });

  it("does not display overflow buttons when a closed column has exactly 15 cards",()=>{
    renderBoard([...makeTasks("completed",15),...makeTasks("cancelled",14)]);
    const completed=screen.getByRole("heading",{name:"Завершено"}).closest("section")!;
    const cancelled=screen.getByRole("heading",{name:"Отменено"}).closest("section")!;
    expect(within(completed).getAllByRole("link")).toHaveLength(15);
    expect(within(cancelled).getAllByRole("link")).toHaveLength(14);
    expect(within(completed).queryByRole("button",{name:/Показать все/})).not.toBeInTheDocument();
    expect(within(cancelled).queryByRole("button",{name:/Показать все/})).not.toBeInTheDocument();
  });
});


describe("Department-specific Kanban columns",()=>{
  it("renames only the first shared intake column for stylists, not their own queue",()=>{
    const renderQueue=(role:string)=>{
      const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
      return render(<QueryClientProvider client={client}>
        <KanbanBoard tasks={[]} columns={["intake.todo","styling.queue","styling.active"]} archives={[]}
         me={{...actor,role}} onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
      </QueryClientProvider>);
    };
    const stylist=renderQueue("stylist");
    expect(screen.getByRole("heading",{name:"Черновик"}).closest("section"))
      .toHaveAttribute("data-column","intake.todo");
    expect(screen.getByRole("heading",{name:"К выполнению"}).closest("section"))
      .toHaveAttribute("data-column","styling.queue");
    expect(screen.getByRole("heading",{name:"В работе"})).toBeInTheDocument();
    stylist.unmount();
    renderQueue("superuser");
    const shared=screen.getAllByRole("heading",{name:"К выполнению"});
    expect(shared).toHaveLength(2);
    expect(shared[0]!.closest("section")).toHaveAttribute("data-column","intake.todo");
    expect(shared[1]!.closest("section")).toHaveAttribute("data-column","styling.queue");
    expect(screen.queryByRole("heading",{name:"Черновик"})).not.toBeInTheDocument();
  });

 const renderRoleBoard=(role:string,items:Task[]=[])=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  return render(<QueryClientProvider client={client}>
   <KanbanBoard tasks={items} columns={["design.queue","design.active","design.review"]} archives={[]}
    me={{...actor,role}} onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
  </QueryClientProvider>);
 };
 it("has distinct design queue, active and combined review columns",()=>{
  renderRoleBoard("designer");
  expect(screen.getByRole("heading",{name:"К выполнению"})).toBeInTheDocument();
  expect(screen.getByRole("heading",{name:"В работе"})).toBeInTheDocument();
  expect(screen.getByRole("heading",{name:"Проверка/Доработка"})).toBeInTheDocument();
  expect(screen.getAllByRole("heading")).toHaveLength(3);
 });
 it("uses the same stable titles for Superuser's overview",()=>{
  renderRoleBoard("superuser");
  expect(screen.getByRole("heading",{name:"Проверка/Доработка"})).toBeInTheDocument();
 });
 it("groups both design review and design rework in the same column",()=>{
  const items:Task[]=[
   {...task,id:"design-review-1",number:21,status:"design_review"},
   {...task,id:"design-rework-1",number:22,status:"design_rework"},
  ];
  renderRoleBoard("designer",items);
  const review=screen.getByRole("heading",{name:"Проверка/Доработка"}).closest("section")!;
  expect(within(review).getAllByRole("link")).toHaveLength(2);
  expect(within(review).getByRole("link",{name:/Заявка №21/})).toBeInTheDocument();
  expect(within(review).getByRole("link",{name:/Заявка №22/})).toBeInTheDocument();
 });
});
