// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {TaskStageComments} from "@/components/tasks/detail/task-stage-comments";
import {TaskActivityFeed} from "@/components/tasks/detail/task-activity-feed";
const toastError=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/toast",()=>({toast:{error:toastError,success:vi.fn(),warning:vi.fn()}}));
import type {ActivityStage} from "@/lib/task-activity";
import type {Profile,TaskStageComment} from "@/lib/types";

afterEach(()=>{cleanup();toastError.mockClear();});
const profiles=new Map<string,Profile>([["alice",{
 id:"alice",full_name:"Алиса",role:"creator",active:true,telegram:null,
}]]);
const entries:TaskStageComment[]=[
 {id:"a",task_id:"task-1",stage_id:"entered:10:in_progress",author_id:"alice",body:"Первый цикл",created_at:"2026-11-18T11:00:00Z"},
 {id:"b",task_id:"task-1",stage_id:"entered:20:in_progress",author_id:"alice",body:"Второй цикл",created_at:"2026-11-18T12:00:00Z"},
 {id:"c",task_id:"task-1",stage_id:"entered:10:in_progress",author_id:"alice",body:"Первый цикл продолжен",created_at:"2026-11-18T13:00:00Z"},
];
const stage=(id:string,started:string):ActivityStage=>({
 id,status:"in_progress",started_at:started,entries:[],
});

describe("Independent per-stage discussions",()=>{
 it("shows author roles and custom role titles beside comment names",()=>{
  const {rerender}=render(<TaskStageComments stageId="entered:10:in_progress"
   comments={entries} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.getAllByLabelText("Роль: Креатор")).toHaveLength(2);
  const custom=new Map(profiles);
  custom.set("alice",{...profiles.get("alice")!,role:"art_reviewer"});
  rerender(<TaskStageComments stageId="entered:10:in_progress"
   comments={entries} profiles={custom} roleNames={new Map([["art_reviewer","Арт-ревьюер"]])}
   canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.getAllByLabelText("Роль: Арт-ревьюер")).toHaveLength(2);
  expect(screen.queryByText("art_reviewer")).not.toBeInTheDocument();
 });

 it("keeps repeated visits to the same status completely separate",()=>{
  const {rerender}=render(<TaskStageComments stageId="entered:10:in_progress"
   comments={entries} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.getByText("Первый цикл")).toBeInTheDocument();
  expect(screen.getByText("Первый цикл продолжен")).toBeInTheDocument();
  expect(screen.queryByText("Второй цикл")).not.toBeInTheDocument();
  rerender(<TaskStageComments stageId="entered:20:in_progress"
   comments={entries} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.getByText("Второй цикл")).toBeInTheDocument();
  expect(screen.queryByText("Первый цикл")).not.toBeInTheDocument();
 });

 it("hides empty stage comments entirely in a completed task, but keeps stages with comments",()=>{
  const {rerender}=render(<TaskStageComments stageId="entered:30:completed"
   comments={entries} profiles={profiles} canWrite={false}
   hideWhenEmpty onSubmit={vi.fn()}/>);
  expect(screen.queryByRole("region",{name:"Комментарии этапа"})).not.toBeInTheDocument();
  expect(screen.queryByText("На этом этапе комментариев пока нет.")).not.toBeInTheDocument();

  rerender(<TaskStageComments stageId="entered:10:in_progress"
   comments={entries} profiles={profiles} canWrite={false}
   hideWhenEmpty onSubmit={vi.fn()}/>);
  expect(screen.getByRole("region",{name:"Комментарии этапа"})).toBeInTheDocument();
  expect(screen.getByText("Первый цикл")).toBeInTheDocument();
  expect(screen.getByText("Первый цикл продолжен")).toBeInTheDocument();
 });
 it("offers collapse only for more than five stage comments and preserves the composer",async()=>{
  const thread=Array.from({length:6},(_,i):TaskStageComment=>({
   id:`message-${i+1}`,task_id:"task-1",stage_id:"entered:10:in_progress",
   author_id:"alice",body:`Сообщение ${i+1}`,
   created_at:`2026-11-18T11:${String(i).padStart(2,"0")}:00Z`,
  }));
  const submit=vi.fn(async()=>undefined);
  const props={stageId:"entered:10:in_progress",profiles,canWrite:true,onSubmit:submit};
  const {rerender}=render(<TaskStageComments {...props} comments={thread.slice(0,5)}/>);
  expect(screen.queryByRole("button",{name:"Свернуть"})).not.toBeInTheDocument();
  expect(screen.getByText("Сообщение 5")).toBeInTheDocument();

  rerender(<TaskStageComments {...props} comments={thread}/>);
  const toggle=screen.getByRole("button",{name:"Свернуть"});
  expect(toggle).toHaveAttribute("aria-expanded","true");
  expect(screen.getByText("Сообщение 6")).toBeInTheDocument();
  fireEvent.click(toggle);
  expect(screen.getByRole("button",{name:"Развернуть"})).toHaveAttribute("aria-expanded","false");
  expect(screen.queryByText("Сообщение 1")).not.toBeInTheDocument();
  expect(screen.queryByText("Сообщение 6")).not.toBeInTheDocument();
  // The input stays available even while the long conversation is collapsed.
  const input=screen.getByRole("textbox",{name:"Новый комментарий этапа"});
  fireEvent.change(input,{target:{value:"Новое сообщение"}});
  fireEvent.click(screen.getByRole("button",{name:"Отправить"}));
  await waitFor(()=>expect(submit).toHaveBeenCalledWith("entered:10:in_progress","Новое сообщение"));
  await waitFor(()=>expect(screen.getByRole("button",{name:"Свернуть"})).toBeInTheDocument());
  expect(screen.getByText("Сообщение 6")).toBeInTheDocument();
 });
 it("keeps the collapsed state scoped to its stage and expands when the count drops to five",()=>{
  const thread=(stageId:string)=>Array.from({length:6},(_,i):TaskStageComment=>({
   id:`${stageId}-${i}`,task_id:"task-1",stage_id:stageId,
   author_id:"alice",body:`${stageId} — ${i+1}`,
   created_at:`2026-11-18T11:${String(i).padStart(2,"0")}:00Z`,
  }));
  const first=thread("entered:10:in_progress");
  const second=thread("entered:20:in_progress");
  const {rerender}=render(<TaskStageComments stageId="entered:10:in_progress"
   comments={[...first,...second]} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  fireEvent.click(screen.getByRole("button",{name:"Свернуть"}));
  expect(screen.queryByText("entered:10:in_progress — 1")).not.toBeInTheDocument();

  rerender(<TaskStageComments stageId="entered:20:in_progress"
   comments={[...first,...second]} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.getByText("entered:20:in_progress — 1")).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Свернуть"})).toHaveAttribute("aria-expanded","true");

  rerender(<TaskStageComments stageId="entered:10:in_progress"
   comments={first.slice(0,5)} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.queryByRole("button",{name:"Развернуть"})).not.toBeInTheDocument();
  expect(screen.getByText("entered:10:in_progress — 1")).toBeInTheDocument();
 });

 it("keeps the empty discussion for a task that is not completed",()=>{
  render(<TaskStageComments stageId="entered:30:review"
   comments={entries} profiles={profiles} canWrite={false}
   onSubmit={vi.fn()}/>);
  expect(screen.getByRole("region",{name:"Комментарии этапа"})).toBeInTheDocument();
  expect(screen.getByText("На этом этапе комментариев пока нет.")).toBeInTheDocument();
 });

 it("posts to the selected stage only and preserves its own draft",async()=>{
  const submit=vi.fn(async (_stageId:string,_body:string)=>undefined);
  render(<TaskStageComments stageId="entered:10:in_progress"
   comments={entries} profiles={profiles} canWrite onSubmit={submit}/>);
  fireEvent.change(screen.getByRole("textbox",{name:"Новый комментарий этапа"}),
   {target:{value:"   Комментарий к первому этапу   "}});
  fireEvent.click(screen.getByRole("button",{name:"Отправить"}));
  await waitFor(()=>expect(submit).toHaveBeenCalledWith("entered:10:in_progress","Комментарий к первому этапу"));
  await waitFor(()=>expect(screen.getByRole("textbox",{name:"Новый комментарий этапа"})).toHaveValue(""));
 });

 it("leaves drafts intact if the server rejects the comment",async()=>{
  const submit=vi.fn(async()=>{throw new Error("Нет прав на этап");});
  render(<TaskStageComments stageId="entered:10:in_progress"
   comments={[]} profiles={profiles} canWrite onSubmit={submit}/>);
  fireEvent.change(screen.getByRole("textbox",{name:"Новый комментарий этапа"}),{target:{value:"Мой черновик"}});
  fireEvent.click(screen.getByRole("button",{name:"Отправить"}));
  await waitFor(()=>expect(toastError).toHaveBeenCalledWith("Нет прав на этап"));
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  expect(screen.getByRole("textbox",{name:"Новый комментарий этапа"})).toHaveValue("Мой черновик");
 });

 it("adds the task number to a comment-photo validation warning",()=>{
  render(<TaskStageComments stageId="entered:10:in_progress"
   comments={[]} profiles={profiles} taskNumber={71} canWrite onSubmit={vi.fn()}/>);
  const invalidPhoto=new File(["broken"],"reference.txt",{type:"text/plain"});
  fireEvent.change(screen.getByLabelText("Выбрать фотографии комментария"),{
   target:{files:[invalidPhoto]},
  });
  expect(toastError).toHaveBeenCalledWith(
   "Заявка №71: Допустимы JPG, PNG, WebP, GIF — до 15 МБ каждый",
  );
 });

 it("permits only text comments in preparation stages, without photo controls",async()=>{
  const submit=vi.fn(async()=>undefined);
  render(<TaskStageComments stageId="entered:30:stylist"
   comments={[]} profiles={profiles} canWrite allowAttachments={false}
   onSubmit={submit}/>);
  expect(screen.queryByRole("button",{name:"Прикрепить фотографии"})).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Выбрать фотографии комментария")).not.toBeInTheDocument();
  fireEvent.change(screen.getByRole("textbox",{name:"Новый комментарий этапа"}),
   {target:{value:"Заявка ждёт назначения"}});
  fireEvent.click(screen.getByRole("button",{name:"Отправить"}));
  await waitFor(()=>expect(submit).toHaveBeenCalledWith(
   "entered:30:stylist","Заявка ждёт назначения"));
 });
 it("respects comments.write, while permitting read-only discussion history",()=>{
  render(<TaskStageComments stageId="entered:20:in_progress"
   comments={entries} profiles={profiles} canWrite={false} onSubmit={vi.fn()}/>);
  expect(screen.getByText("Второй цикл")).toBeInTheDocument();
  expect(screen.queryByRole("textbox",{name:"Новый комментарий этапа"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Отправить"})).not.toBeInTheDocument();
 });

 it("renders one independent thread within each expanded lifecycle visit",()=>{
  const stages=[stage("entered:20:in_progress","2026-11-18T12:00:00Z"),
   stage("entered:10:in_progress","2026-11-18T10:00:00Z")];
  render(<TaskActivityFeed stages={stages} profiles={profiles}
   renderStageComments={stage=><TaskStageComments key={stage.id}
    stageId={stage.id} comments={entries} profiles={profiles}
    canWrite={false} onSubmit={vi.fn()}/>}
  />);
  const discussions=screen.getAllByRole("region",{name:"Комментарии этапа",hidden:true});
  expect(discussions).toHaveLength(2);
  // The workflow is displayed chronologically, so the old visit is first.
  const oldest=discussions[0]!;
  const newest=discussions[1]!;
  expect(within(oldest).getByText("Первый цикл")).toBeInTheDocument();
  expect(within(oldest).queryByText("Второй цикл")).not.toBeInTheDocument();
  expect(within(newest).getByText("Второй цикл")).toBeInTheDocument();
  expect(within(newest).queryByText("Первый цикл")).not.toBeInTheDocument();
 });
});
