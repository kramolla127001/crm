// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import {TaskActivityTabs} from "@/components/tasks/detail/task-activity-tabs";
import {flattenStageComments,flattenTaskHistory,historyLogRecords} from "@/lib/task-activity";
import type {ActivityStage} from "@/lib/task-activity";
import type {Profile,TaskStageComment} from "@/lib/types";

afterEach(cleanup);
const employees=new Map<string,Profile>([
 ["creator",{id:"creator",full_name:"Креатор",role:"creator",active:true,telegram:null}],
 ["stylist",{id:"stylist",full_name:"Стилист",role:"stylist",active:true,telegram:null}],
]);
const stages:ActivityStage[]=[
 {id:"latest",status:"review",started_at:"2026-11-18T11:00:00Z",entries:[]},
 {id:"second",status:"in_progress",started_at:"2026-11-18T10:00:00Z",entries:[
  {id:"finish",source:"event",action:"submit_ai",actor_id:"creator",
   created_at:"2026-11-18T11:00:00Z",details:{before:{status:"in_progress"},after:{status:"review"}},status:"in_progress"},
  {id:"upload1",source:"event",action:"asset_version",actor_id:"creator",
   created_at:"2026-11-18T10:20:00Z",details:{slot_id:"slot1",version:1,kind:"ai"},status:"in_progress"},
 ]},
 {id:"oldest",status:"to_do",started_at:"2026-11-18T09:00:00Z",entries:[
  {id:"claim",source:"event",action:"claim",actor_id:"creator",
   created_at:"2026-11-18T10:00:00Z",details:{before:{status:"to_do"},after:{status:"in_progress"}},status:"to_do"},
  {id:"create",source:"event",action:"created",actor_id:"stylist",
   created_at:"2026-11-18T09:00:00Z",details:null,status:"to_do"},
 ]},
];
const stageComments:TaskStageComment[]=[
 {id:"c1",stage_id:"oldest",task_id:"task",author_id:"stylist",
  created_at:"2026-11-18T09:30:00Z",body:"Референсы проверены"},
 {id:"c2",stage_id:"second",task_id:"task",author_id:"creator",
  created_at:"2026-11-18T10:40:00Z",body:"Фотографии готовы"},
 {id:"c3",stage_id:"latest",task_id:"task",author_id:"stylist",
  created_at:"2026-11-18T11:20:00Z",body:"Всё отлично"},
];
const baseProps={
 stages,historyStages:stages,logStages:stages,canReadHistory:true,canReadLogs:true,
 profiles:employees,slots:[],stageComments,canReadComments:true,
 onOpenPhoto:vi.fn(),
};
const open=(name:string)=>fireEvent.keyDown(screen.getByRole("tab",{name}),{key:"Enter"});

describe("Task history, stage comments and JSON logs",()=>{
 it("keeps the navigation at the bottom, below each scrollable activity panel",()=>{
  const {container}=render(<TaskActivityTabs {...baseProps}/>);
  const root=container.querySelector('[aria-label="Вкладки активности заявки"]');
  const list=screen.getByRole("tablist");
  expect(root?.lastElementChild).toBe(list);
  for(const name of ["История","Комментарии","Логи"]){
   open(name);
   const panel=screen.getByRole("tabpanel",{name});
   expect(panel.compareDocumentPosition(list)&Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
   expect(panel.className).toContain("overflow-y-auto");
   expect(panel.className).toContain("max-h-[42dvh]");
  }
 });
 it("starts with every bottom tab unselected",()=>{
  render(<TaskActivityTabs {...baseProps}/>);
  expect(screen.queryByRole("tabpanel")).not.toBeInTheDocument();
  for(const name of ["История","Комментарии","Логи"]){
   expect(screen.getByRole("tab",{name})).toHaveAttribute("aria-selected","false");
  }
 });
 it.each(["История","Комментарии","Логи"])(
  "closes %s when its active trigger is pressed again, without changing other content",(name)=>{
   render(<TaskActivityTabs {...baseProps}/>);
   open(name);
   expect(screen.getByRole("tabpanel",{name})).toBeInTheDocument();
   expect(screen.getByRole("tab",{name})).toHaveAttribute("aria-selected","true");
   open(name);
   expect(screen.queryByRole("tabpanel")).not.toBeInTheDocument();
   for(const title of ["История","Комментарии","Логи"]){
    expect(screen.getByRole("tab",{name:title})).toHaveAttribute("aria-selected","false");
   }
   open(name);
   expect(screen.getByRole("tabpanel",{name})).toBeInTheDocument();
  }
 );
 it("switches from one open tab to another on pointer press, then closes the active tab",()=>{
  render(<TaskActivityTabs {...baseProps}/>);
  const history=screen.getByRole("tab",{name:"История"});
  const comments=screen.getByRole("tab",{name:"Комментарии"});
  const pointerClick=(button:HTMLElement)=>{
   fireEvent.pointerDown(button,{pointerType:"mouse",button:0});
   fireEvent.mouseDown(button,{button:0});
   fireEvent.click(button);
  };
  pointerClick(history);
  expect(screen.getByRole("tabpanel",{name:"История"})).toBeInTheDocument();
  pointerClick(comments);
  expect(screen.queryByRole("tabpanel",{name:"История"})).not.toBeInTheDocument();
  expect(screen.getByRole("tabpanel",{name:"Комментарии"})).toBeInTheDocument();
  pointerClick(comments);
  expect(screen.queryByRole("tabpanel")).not.toBeInTheDocument();
  pointerClick(history);
  expect(screen.getByRole("tabpanel",{name:"История"})).toBeInTheDocument();
 });
 it("keeps all audit events, including earlier visits, only in History",()=>{
  const all=flattenTaskHistory(stages);
  expect(all.map(x=>x.entry.action)).toEqual(["created","claim","photo_upload_group","submit_ai"]);
  render(<TaskActivityTabs {...baseProps}/>);
  open("История");
  const panel=screen.getByRole("tabpanel",{name:"История"});
  expect(within(panel).getByText("Заявка создана")).toBeInTheDocument();
  expect(within(panel).getByText("Загружена фотография")).toBeInTheDocument();
  expect(within(panel).queryByText("Референсы проверены")).not.toBeInTheDocument();
 });
 it("aggregates all stage comments with their actual statuses instead of task-level comments",()=>{
  const all=flattenStageComments(stages,stageComments);
  expect(all.map(x=>x.entry.id)).toEqual(["c1","c2","c3"]);
  expect(all.map(x=>x.status)).toEqual(["to_do","in_progress","review"]);
  render(<TaskActivityTabs {...baseProps}/>);
  open("Комментарии");
  const panel=screen.getByRole("tabpanel",{name:"Комментарии"});
  for(const item of ["Референсы проверены","Фотографии готовы","Всё отлично"]){
   expect(within(panel).getByText(item)).toBeInTheDocument();
  }
  expect(within(panel).getAllByText("К выполнению").length).toBeGreaterThan(0);
  expect(within(panel).getAllByLabelText("Роль: Стилист")).toHaveLength(2);
  expect(within(panel).getByLabelText("Роль: Креатор")).toBeInTheDocument();
  // Aggregated comments are read-only even for roles permitted to write in stages.
  expect(within(panel).queryByRole("textbox")).not.toBeInTheDocument();
  expect(within(panel).queryByRole("button",{name:"Отправить"})).not.toBeInTheDocument();
  expect(within(panel).queryByRole("button",{name:"Прикрепить фотографии"})).not.toBeInTheDocument();
 });
 it("keeps the complete JSON audit log without visual event cards",()=>{
  render(<TaskActivityTabs {...baseProps}/>);
  open("Логи");
  const code=screen.getByLabelText("JSON лог событий");
  expect(JSON.parse(code.textContent??"")).toEqual(historyLogRecords(flattenTaskHistory(stages)));
  expect(screen.queryByText("Заявка создана")).not.toBeInTheDocument();
 });
 it("hides stage comments when the role cannot read them",()=>{
  render(<TaskActivityTabs {...baseProps} canReadComments={false}/>);
  open("Комментарии");
  expect(screen.getByText("Комментарии недоступны для вашей роли.")).toBeInTheDocument();
  expect(screen.queryByText("Всё отлично")).not.toBeInTheDocument();
  expect(screen.queryByRole("textbox",{name:"Новый комментарий"})).not.toBeInTheDocument();
 });
 it("allows JSON logs without history and history without JSON logs independently",()=>{
  const {rerender}=render(<TaskActivityTabs {...baseProps} canReadHistory={false}/>);
  expect(screen.queryByRole("tab",{name:"История"})).not.toBeInTheDocument();
  open("Логи");
  expect(screen.getByLabelText("JSON лог событий")).toBeInTheDocument();
  rerender(<TaskActivityTabs {...baseProps} canReadLogs={false}/>);
  expect(screen.queryByRole("tab",{name:"Логи"})).not.toBeInTheDocument();
  expect(screen.queryByLabelText("JSON лог событий")).not.toBeInTheDocument();
  expect(screen.getByRole("tab",{name:"История"})).toBeInTheDocument();
 });
 it("hides both audit tabs without either right, retaining comments",()=>{
  render(<TaskActivityTabs {...baseProps} canReadHistory={false} canReadLogs={false}/>);
  expect(screen.queryByRole("tab",{name:"История"})).not.toBeInTheDocument();
  expect(screen.queryByRole("tab",{name:"Логи"})).not.toBeInTheDocument();
  expect(screen.getByRole("tab",{name:"Комментарии"})).toBeInTheDocument();
 });
 it("never treats structural stage events as privileged history or logs",()=>{
  render(<TaskActivityTabs {...baseProps} historyStages={[]} logStages={[]}/>);
  open("История");
  expect(screen.getByText("Событий пока нет.")).toBeInTheDocument();
  open("Логи");
  expect(screen.getByLabelText("JSON лог событий")).toHaveTextContent("[]");
 });
 it("allows read-only browsing without submitting",()=>{
  render(<TaskActivityTabs {...baseProps}/>);
  open("Комментарии");
  expect(screen.getByText("Фотографии готовы")).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Отправить"})).not.toBeInTheDocument();
 });
});
