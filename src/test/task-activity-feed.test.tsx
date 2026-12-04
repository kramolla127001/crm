// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import {TaskActivityFeed} from "@/components/tasks/detail/task-activity-feed";
import type {ActivityStage} from "@/lib/task-activity";
import {unifiedReviewStages} from "@/lib/unified-review";
import type {Profile} from "@/lib/types";

afterEach(cleanup);

const stages:ActivityStage[]=[
 {id:"new",status:"in_progress",started_at:"2026-11-20T06:45:00Z",entries:[]},
 {id:"old",status:"to_do",started_at:"2026-11-19T12:54:00Z",entries:[]},
];
const profiles=new Map<string,Profile>();

describe("Task stage ordering",()=>{
 it("opens the current stage only across all workflow statuses",()=>{
  const statuses:ActivityStage["status"][]=[
    "to_do","stylist","in_progress","review","rework","ready",
    "testing","design","design_review","design_rework","completed","cancelled",
  ];
  for(const status of statuses){
    const current:ActivityStage={
      id:`active-${status}`,status,started_at:"2026-11-20T12:00:00Z",entries:[],
    };
    const historic:ActivityStage={
      id:"old-to_do",status:"to_do",started_at:"2026-11-19T12:00:00Z",entries:[],
    };
    const visits=status==="to_do"?[current]:[current,historic];
    const {container,unmount}=render(<TaskActivityFeed stages={visits} profiles={profiles}/>);
    const all=[...container.querySelectorAll("details")];
    expect(all.filter(stage=>stage.open),status).toHaveLength(1);
    expect(container.querySelector<HTMLDetailsElement>("details#current-task-stage")?.open,status).toBe(true);
    expect(all.filter(stage=>stage.id!=="current-task-stage").every(stage=>!stage.open),status)
      .toBe(true);
    unmount();
  }
 });

 it("shows the normal stages in Kanban order",()=>{
  const {container}=render(<TaskActivityFeed stages={stages} profiles={profiles}/>);
  const sections=[...container.querySelectorAll("details")];
  expect(sections).toHaveLength(2);
  expect(within(sections[0]!).getByText("К выполнению")).toBeInTheDocument();
  expect(within(sections[1]!).getByText("В работе")).toBeInTheDocument();
  expect(sections[0]!.open).toBe(false);
  expect(sections[1]!.open).toBe(true);
 });
 it("collapses all previous stages whenever an in-modal status change opens a new visit",()=>{
  const feed=(visits:readonly ActivityStage[])=><TaskActivityFeed
   key={`task-67:${visits[0]?.status}:${visits[0]?.id}`}
   stages={visits} profiles={profiles}/>;
  const {container,rerender}=render(feed(stages));
  // A user may manually open a historical stage while inspecting the task.
  const history=container.querySelectorAll("details")[0]!;
  fireEvent.click(history.querySelector("summary")!);
  expect([...container.querySelectorAll("details")].filter(stage=>stage.open)).toHaveLength(2);

  // A status change through Details creates a new current visit.
  const review:ActivityStage={
   id:"entered:review-1:review",status:"review",
   started_at:"2026-11-20T07:30:00Z",entries:[],
  };
  rerender(feed([review,...stages]));
  let expanded=[...container.querySelectorAll("details")].filter(stage=>stage.open);
  expect(expanded).toHaveLength(1);
  expect(within(expanded[0]!).getByText("Проверка")).toBeInTheDocument();

  // Even when the user revisits a previous status, only its new visit is open.
  const returned:ActivityStage={
   id:"entered:work-2:in_progress",status:"in_progress",
   started_at:"2026-11-20T08:00:00Z",entries:[],
  };
  rerender(feed([returned,review,stages[1]!]));
  expanded=[...container.querySelectorAll("details")].filter(stage=>stage.open);
  expect(expanded).toHaveLength(1);
  expect(within(expanded[0]!).getByText("В работе")).toBeInTheDocument();
 });

 it("reapplies default collapse when the same status enters a new substage",()=>{
  const show=(substage:string)=><TaskActivityFeed
   key={`task-67:stylist:${substage}`} stages={[
    {id:"current-stylist",status:"stylist",started_at:"2026-11-20T08:00:00Z",entries:[]},
    {id:"previous-todo",status:"to_do",started_at:"2026-11-19T08:00:00Z",entries:[]},
   ]} profiles={profiles}/>;
  const {container,rerender}=render(show("styling.queue"));
  const old=[...container.querySelectorAll("details")].find(el=>el.id!=="current-task-stage")!;
  fireEvent.click(old.querySelector("summary")!);
  expect(old.open).toBe(true);
  rerender(show("styling.active"));
  expect([...container.querySelectorAll("details")].filter(stage=>stage.open)).toHaveLength(1);
  expect(container.querySelector<HTMLDetailsElement>("details#current-task-stage")?.open).toBe(true);
 });
 it("does not replace an intentionally hidden empty gallery with a placeholder",()=>{
  const {container}=render(<TaskActivityFeed stages={stages} profiles={profiles}
   renderStageMedia={()=>null}/>);
  expect(screen.queryByText("Фотографии пока не добавлены.")).not.toBeInTheDocument();
  for(const stage of container.querySelectorAll("details")) {
   expect(stage.querySelector("div.border-t")).toBeNull();
  }
  expect(container.querySelectorAll("details")).toHaveLength(2);
 });
 it("honors user toggles but ignores programmatic stage-toggle events",()=>{
  const {container,rerender}=render(<TaskActivityFeed stages={stages} profiles={profiles}/>);
  const old=[...container.querySelectorAll("details")].find(el=>el.id!=="current-task-stage")!;
  expect(old.open).toBe(false);
  // Browsers fire native toggle events when React applies the open property.
  fireEvent(old,new Event("toggle"));
  expect(old.open).toBe(false);
  fireEvent.click(old.querySelector("summary")!);
  expect(old.open).toBe(true);
  rerender(<TaskActivityFeed stages={[...stages]} profiles={profiles}/>);
  expect(old.open).toBe(true);
  fireEvent.click(old.querySelector("summary")!);
  expect(old.open).toBe(false);
  expect(container.querySelector<HTMLDetailsElement>("details#current-task-stage")?.open).toBe(true);
 });

 it("preserves the original newest-first index used by stage media and comments",()=>{
  const photos=vi.fn((stage:ActivityStage,index:number)=><p>{stage.id}:media:{index}</p>);
  const comments=vi.fn((stage:ActivityStage,index:number)=><p>{stage.id}:comments:{index}</p>);
  render(<TaskActivityFeed stages={stages} profiles={profiles}
   renderStageMedia={photos} renderStageComments={comments}/>);
  expect(photos.mock.calls.map(([stage,index])=>[stage.id,index]))
   .toEqual([["old",1],["new",0]]);
  expect(comments.mock.calls.map(([stage,index])=>[stage.id,index]))
   .toEqual([["old",1],["new",0]]);
  expect(screen.getByText("new:media:0")).toBeInTheDocument();
 });
 it("fixes stage order to Kanban even after revisiting an earlier status",()=>{
  // Task status can be overridden backwards: latest visit need not be the
  // rightmost stage. Only the current visit (index 0) remains expanded.
  const revisited:ActivityStage[]=[
   {id:"active-stylist",status:"stylist",started_at:"2026-11-20T12:00:00Z",entries:[]},
   {id:"review",status:"review",started_at:"2026-11-20T11:00:00Z",entries:[]},
   {id:"work",status:"in_progress",started_at:"2026-11-20T10:00:00Z",entries:[]},
   {id:"created",status:"to_do",started_at:"2026-11-20T09:00:00Z",entries:[]},
  ];
  const media=vi.fn((stage:ActivityStage,index:number)=><span>{stage.id}:{index}</span>);
  const {container}=render(<TaskActivityFeed stages={revisited} profiles={profiles}
   renderStageMedia={media}/>);
  const sections=[...container.querySelectorAll("details")];
  expect(sections).toHaveLength(4);
  for(const [index,label] of ["К выполнению","У стилиста","В работе","Проверка"].entries()){
   expect(within(sections[index]!).getByText(label)).toBeInTheDocument();
  }
  expect(sections.map(section=>section.open)).toEqual([false,true,false,false]);
  expect(sections[1]).toHaveAttribute("id","current-task-stage");
  expect(media.mock.calls.map(([stage,index])=>[stage.id,index]))
   .toEqual([["created",3],["active-stylist",0],["work",2],["review",1]]);
 });
 it("follows the Kanban design and review ordering even if events have a different chronology",()=>{
  const nonLinear:ActivityStage[]=[
   {id:"design-rework",status:"design_rework",started_at:"2026-11-20T13:00:00Z",entries:[]},
   {id:"design-review",status:"design_review",started_at:"2026-11-20T12:00:00Z",entries:[]},
   {id:"ready",status:"ready",started_at:"2026-11-20T11:00:00Z",entries:[]},
   {id:"design",status:"design",started_at:"2026-11-20T10:00:00Z",entries:[]},
   {id:"testing",status:"testing",started_at:"2026-11-20T09:00:00Z",entries:[]},
  ];
  const {container}=render(<TaskActivityFeed stages={nonLinear} profiles={profiles}/>);
  const sections=[...container.querySelectorAll("details")];
  for(const [index,label] of [
   "Готово","Тестирование","Дизайн","Согласование дизайна","Доработка дизайна",
  ].entries()){
   expect(within(sections[index]!).getByText(label)).toBeInTheDocument();
  }
 });
 it("shows one current review accordion and a correction badge instead of a separate rework step",()=>{
  const visits:ActivityStage[]=[
   {id:"entered:reject:rework",status:"rework",started_at:"2026-11-18T13:00:00Z",entries:[]},
   {id:"entered:submit:review",status:"review",started_at:"2026-11-18T12:00:00Z",entries:[]},
   {id:"started",status:"in_progress",started_at:"2026-11-18T11:00:00Z",entries:[]},
  ];
  const visible=unifiedReviewStages(visits);
  const {container}=render(<TaskActivityFeed stages={visible} profiles={profiles}
   renderStageTag={(_stage,index)=>index===0?<span>На доработке · Цикл 1</span>:null}
   renderStageMedia={(_stage,index)=><div>{index===0?"Доступна замена фотографий":"Архив"}</div>}
  />);
  expect(container.querySelectorAll("details")).toHaveLength(2);
  const active=container.querySelector<HTMLDetailsElement>("details#current-task-stage")!;
  expect(within(active as HTMLElement).getByText("Проверка")).toBeInTheDocument();
  expect(within(active as HTMLElement).getByText("На доработке · Цикл 1")).toBeInTheDocument();
  expect(within(active as HTMLElement).getByText("Доступна замена фотографий")).toBeInTheDocument();
  expect(screen.queryByText("Доработка",{exact:true})).not.toBeInTheDocument();
 });
 it("still renders the active single stage normally",()=>{
  const {container}=render(<TaskActivityFeed stages={[stages[0]!]} profiles={profiles}/>);
  const sections=container.querySelectorAll("details");
  expect(sections).toHaveLength(1);
  expect(sections[0]?.open).toBe(true);
 });

 for(const status of ["rework","design_rework"] as const){
  it(`places the current ${status} reason after photos and before stage comments`,()=>{
   const stage:ActivityStage={
    id:`entered:reject-1:${status}`,status,
    started_at:"2026-11-20T12:00:00Z",entries:[],
   };
   const galleryLabel=status==="rework"?"AI-изображения":"Дизайн";
   const {container}=render(<TaskActivityFeed stages={[stage]} profiles={profiles}
    renderCurrentNotice={()=><section aria-label="Причина доработки">Исправить изображения</section>}
    renderStageMedia={()=><section aria-label={galleryLabel}>Фотографии</section>}
    renderStageComments={()=><section aria-label="Комментарии этапа">Обсуждение</section>}
   />);
   const sections=[...container.querySelectorAll("section[aria-label]")];
   expect(sections.map(section=>section.getAttribute("aria-label")))
    .toEqual([galleryLabel,"Причина доработки","Комментарии этапа"]);
   expect(screen.getByText("Исправить изображения")).toBeInTheDocument();
   expect(screen.queryByText("Что нужно сделать")).not.toBeInTheDocument();
   expect(screen.queryByRole("list",{name:"Шаги текущего этапа"})).not.toBeInTheDocument();
  });
 }
 it("never renders a workflow checklist on current or historical stages",()=>{
  const {container}=render(<TaskActivityFeed stages={stages} profiles={profiles}
   renderStageMedia={stage=><section>{stage.status}: фотографии</section>}
  />);
  expect(container.querySelector('[aria-label="Что нужно сделать на текущем этапе"]')).toBeNull();
  expect(screen.queryByText("Ожидается действие")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Начать работу"})).not.toBeInTheDocument();
 });

});
