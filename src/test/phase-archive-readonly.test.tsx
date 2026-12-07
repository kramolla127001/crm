// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {PhaseArchiveDialog} from "@/components/tasks/phase-archive-dialog";
import type {PhaseArchiveDetail,PhaseArchiveSummary} from "@/lib/api";
import type {Profile} from "@/lib/types";

const fetchArchive=vi.hoisted(()=>vi.fn());
const signedUrl=vi.hoisted(()=>vi.fn());
vi.mock("@/lib/api",async importOriginal=>{
 const original=await importOriginal<typeof import("@/lib/api")>();
 return {...original,fetchPhaseArchive:fetchArchive,signedUrl};
});
afterEach(()=>{cleanup();fetchArchive.mockReset();signedUrl.mockReset();});

const archive:PhaseArchiveSummary={
 run_id:"run-archive-1",task_id:"task-archived",phase:"creator",iteration:1,
 assignee_id:"creator-1",captured_at:"2026-11-20T12:00:00Z",
 number:25,ld_article:"LD-ARCHIVE",priority:"Medium",category_id:"category-1",
};
const snapshot:PhaseArchiveDetail={
 run_id:archive.run_id,task_id:archive.task_id,
 phase:archive.phase,iteration:archive.iteration,assignee_id:archive.assignee_id,
 captured_at:archive.captured_at,completed_at:archive.captured_at,event_cutoff_id:5,
 task_snapshot:{
  id:archive.task_id,number:archive.number,ld_article:"LD-ARCHIVE",
  status:"ready",archive_status:"review",description:"Описание снимка",
  priority:"Medium",category_id:"category-1",created_by:"manager-1",
  creator_id:"creator-1",stylist_id:null,designer_id:null,created_at:"2026-11-19T12:00:00Z",
  current_cycle:1,deadline_at:"2026-12-15T12:00:00Z",
 },
 file_versions:[],
 event_snapshot:{
  events:[{id:1,action:"submit_ai",created_at:"2026-11-20T09:00:00Z"}],
  comments:[{id:2,body:"Исторический комментарий",created_at:"2026-11-20T10:00:00Z"}],
  stage_comments:[],
 },
};
const role=(permissions:string[]):Profile=>({
 id:"creator-1",role:"creator",active:true,full_name:"Креатор",
 permissions,telegram:null,
} as Profile);
function mount(me:Profile){
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}>
  <PhaseArchiveDialog archive={archive} onClose={vi.fn()} me={me} profiles={[me]}/>
 </QueryClientProvider>);
 return client;
}
describe("Archived Done task detail uses the live modal design without editors",()=>{
 it("renders the familiar full-height details rail and a frozen Done status",async()=>{
  fetchArchive.mockResolvedValue(snapshot);
  mount(role(["tasks.view_details","history.view","comments.view"]));
  const dialog=await screen.findByRole("dialog");
  expect(await within(dialog).findByText("Описание снимка")).toBeInTheDocument();
  expect(dialog).toHaveAttribute("data-state","open");
  const rail=within(dialog).getByRole("complementary",{name:"Сведения архивной заявки"});
  expect(rail).toHaveTextContent("У креатора: Готово");
  expect(rail).toHaveTextContent("Артикул");
  expect(rail).toHaveTextContent("LD-ARCHIVE");
  expect(dialog).toHaveTextContent("Завершённый этап");
  expect(dialog).toHaveTextContent("Только просмотр");
  expect(within(dialog).getByRole("region",{name:"Нижнее меню заявки"})).toBeInTheDocument();
  // Neither an editor, an assignment action nor an upload control exists in a frozen snapshot.
  expect(within(dialog).queryByRole("button",{name:/Редактировать|Изменить|Назначить|Взять в работу|Сохранить|Загрузить|Заменить|Удалить|Отправить на проверку/})).not.toBeInTheDocument();
  expect(within(dialog).queryByRole("textbox")).not.toBeInTheDocument();
  expect(within(dialog).queryByRole("combobox")).not.toBeInTheDocument();
  expect(within(dialog).queryByRole("button",{name:/календарь/i})).not.toBeInTheDocument();
 });
 it("hides the empty archived photo section without hiding the completed stage",async()=>{
  fetchArchive.mockResolvedValue(snapshot);
  mount(role(["tasks.view_details"]));
  const dialog=await screen.findByRole("dialog");
  expect(await within(dialog).findByText("Описание снимка")).toBeInTheDocument();
  expect(within(dialog).queryByText("На момент завершения этапа фотографии отсутствовали."))
   .not.toBeInTheDocument();
  expect(within(dialog).queryByText("Фотографии пока не добавлены."))
   .not.toBeInTheDocument();
  expect(within(dialog).queryByLabelText("Фотографии этапа"))
   .not.toBeInTheDocument();
  expect(within(dialog).getByText("Завершённый этап · только просмотр")).toBeInTheDocument();
 });
 it("shows every earlier status and the completed stage, not a single Done card",async()=>{
  const historical:PhaseArchiveDetail={...snapshot,event_cutoff_id:7,
   event_snapshot:{...snapshot.event_snapshot,events:[
    {id:1,action:"create",created_at:"2026-11-19T12:00:00Z"},
    {id:2,action:"route_styling",created_at:"2026-11-19T13:00:00Z",
     details:{before:{status:"to_do"},after:{status:"stylist"}}},
    {id:3,action:"finish_stylist",created_at:"2026-11-19T15:00:00Z",
     details:{before:{status:"stylist"},after:{status:"in_progress"}}},
    {id:4,action:"submit_ai",created_at:"2026-11-19T17:00:00Z",
     details:{before:{status:"in_progress"},after:{status:"review"}}},
    {id:5,action:"stylist_review",created_at:"2026-11-20T09:00:00Z"},
    {id:6,action:"approve_ai",created_at:archive.captured_at,
     details:{before:{status:"review"},after:{status:"ready"}}},
   ]}};
  fetchArchive.mockResolvedValue(historical);
  mount(role(["tasks.view_details","history.view","comments.view"]));
  const dialog=await screen.findByRole("dialog");
  const stages=await within(dialog).findByRole("region",{name:"Этапы архивной заявки"});
  expect(within(stages).getByText("К выполнению")).toBeInTheDocument();
  expect(within(stages).getByText("У стилиста")).toBeInTheDocument();
  expect(within(stages).getByText("В работе")).toBeInTheDocument();
  expect(within(stages).getByText("Проверка")).toBeInTheDocument();
  // The next technical status already entered on approval is not part of
  // this frozen creator snapshot.
  // Only the archive banner and sidebar show completion; stage headings do not.
  expect(within(stages).queryByText("Готово")).not.toBeInTheDocument();
  expect(within(stages).queryByText("Тестирование")).not.toBeInTheDocument();
  expect(within(dialog).getByText("Завершённый этап · только просмотр")).toBeInTheDocument();
  expect(within(dialog).queryByText(/Итерация 1 · Снимок/)).not.toBeInTheDocument();
  expect(within(dialog).getByRole("tab",{name:"История"})).toBeInTheDocument();
 });
 it("hides event and comment tabs for roles without the respective rights",async()=>{
  fetchArchive.mockResolvedValue(snapshot);
  mount(role(["tasks.view_details"]));
  expect(await screen.findByText("Описание снимка")).toBeInTheDocument();
  expect(screen.queryByRole("tab",{name:"История"})).not.toBeInTheDocument();
  expect(screen.queryByRole("tab",{name:"Комментарии"})).not.toBeInTheDocument();
  expect(screen.queryByText("Исторический комментарий")).not.toBeInTheDocument();
 });
 it("does not reuse a privileged archive snapshot after its viewer loses rights",async()=>{
  fetchArchive.mockResolvedValue(snapshot);
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  const prior=role(["tasks.view_details","history.view","comments.view"]);
  const renderDialog=(me:Profile)=><QueryClientProvider client={client}>
   <PhaseArchiveDialog archive={archive} onClose={vi.fn()} me={me} profiles={[me]}/>
  </QueryClientProvider>;
  const view=render(renderDialog(prior));
  expect(await screen.findByRole("tab",{name:"История"})).toBeInTheDocument();
  view.rerender(renderDialog(role(["tasks.view_details"])));
  expect(screen.queryByRole("tab",{name:"История"})).not.toBeInTheDocument();
  expect(screen.queryByRole("tab",{name:"Комментарии"})).not.toBeInTheDocument();
  await waitFor(()=>expect(fetchArchive.mock.calls.length).toBeGreaterThanOrEqual(2));
 });
 it("renders revisions as one archival tile and previews old versions without replacement",async()=>{
  fetchArchive.mockResolvedValue({...snapshot,file_versions:[
   {slot_id:"slot-a",version_id:"version-2",path:"archive/v2.jpg",filename:"v2.jpg",
    kind:"ai",version_number:2,created_at:"2026-11-20T10:00:00Z"},
   {slot_id:"slot-a",version_id:"version-1",path:"archive/v1.jpg",filename:"v1.jpg",
    kind:"ai",version_number:1,created_at:"2026-11-20T08:00:00Z"},
  ]});
  signedUrl.mockResolvedValue("https://example.com/image.jpg");
  mount(role(["tasks.view_details","history.view"]));
  expect(await screen.findByRole("dialog")).toBeInTheDocument();
  const area=await screen.findByRole("region",{name:"Этапы архивной заявки"});
  expect(within(area).getAllByTestId("photo-version-badge")).toHaveLength(1);
  expect(within(area).getByTestId("photo-version-badge")).toHaveTextContent("v2");
  expect(within(area).getByText("1 фото")).toBeInTheDocument();
  fireEvent.keyDown(within(area).getByRole("button",{name:"Просмотреть версии фото v2.jpg"}),{key:"Enter",code:"Enter"});
  const item=await screen.findByRole("menuitem",{
   name:/Версия 1 файла v1.jpg доступна только для просмотра/,
  });
  fireEvent.click(item);
  await waitFor(()=>expect(signedUrl).toHaveBeenCalledWith("archive/v1.jpg"));
  expect(screen.queryByRole("button",{name:/Заменить фотографию/})).not.toBeInTheDocument();
 });
 it("shows historical read-only material without any photo replacement action",async()=>{
  fetchArchive.mockResolvedValue({...snapshot,file_versions:[{
   version_id:"photo-1",path:"archive/ai-1.jpg",filename:"ai-1.jpg",
   kind:"ai",version_number:1,created_at:"2026-11-20T09:00:00Z",
  }]});
  signedUrl.mockResolvedValue("https://example.com/signed-image.jpg");
  mount(role(["tasks.view_details","history.view"]));
  const button=await screen.findByRole("button",{name:"Просмотреть фото ai-1.jpg"});
  expect(button).toBeInTheDocument();
  // Frozen images use the same compact card and version badge as live task galleries.
  expect(screen.getByTestId("photo-version-badge")).toHaveTextContent("v1");
  expect(screen.getByRole("button",{name:"Скачать фото ai-1.jpg"})).toBeInTheDocument();
  expect(screen.queryByText("ai-1.jpg")).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Заменить|Удалить фотографию|Выбрать версию/})).not.toBeInTheDocument();
  expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
  await waitFor(()=>expect(fetchArchive).toHaveBeenCalledWith("run-archive-1"));
 });
});
