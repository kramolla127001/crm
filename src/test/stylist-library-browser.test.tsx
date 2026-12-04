// @vitest-environment jsdom
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {StylistLibraryBrowser} from "@/components/tasks/detail/stylist-library-browser";
import {FileDropzone} from "@/components/tasks/upload";

const mocks=vi.hoisted(()=>({
 fetch:vi.fn(),attach:vi.fn(),success:vi.fn(),error:vi.fn(),warning:vi.fn(),
}));
vi.mock("@/lib/api",async(importActual)=>{
 const actual=await importActual<typeof import("@/lib/api")>();
 return {...actual,
  fetchStylistLibrary:mocks.fetch,attachStylistLibraryPhotos:mocks.attach,
 };
});
vi.mock("@/lib/toast",()=>({toast:{
 success:mocks.success,error:mocks.error,warning:mocks.warning,
}}));
const root={ok:true,folder:"",offset:0,has_more:false,files:[],
 folders:[{type:"folder",name:"Образы",path:"Образы"}]};
const item={type:"file",name:"reference.png",path:"Образы/reference.png",
 size:2048,mime_type:"image/png",updated_at:"2026-11-29T08:00:00Z",
 preview_url:"https://example.com/signed.png"};
const folder={ok:true,folder:"Образы",offset:0,has_more:false,
 folders:[],files:[item]};
function view(remaining=20,onBusyChange=vi.fn()){
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}>
  <StylistLibraryBrowser taskId="task-1" remaining={remaining} onBusyChange={onBusyChange}/>
 </QueryClientProvider>);
 return {client,onBusyChange};
}
beforeEach(()=>{
 vi.clearAllMocks();
 mocks.fetch.mockImplementation((_taskId:string,path:string)=>
  Promise.resolve(path==="Образы"?folder:root));
 mocks.attach.mockResolvedValue({added:[item.path],failures:[]});
});
afterEach(cleanup);

describe("in-gallery Supabase file explorer",()=>{
 it("browses folders, previews a file, selects and attaches via authorized gateway",async()=>{
  const {onBusyChange}=view();
  expect(await screen.findByText("Образы")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:/Образы/}));
  expect(await screen.findByText("reference.png")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Выбрать reference.png"}));
  expect(screen.getByRole("button",{name:"Добавить выбранные (1)"})).toBeEnabled();
  fireEvent.click(screen.getByRole("button",{name:"Добавить выбранные (1)"}));
  await waitFor(()=>expect(mocks.attach).toHaveBeenCalledWith("task-1",["Образы/reference.png"]));
  await waitFor(()=>expect(mocks.success).toHaveBeenCalled());
  expect(onBusyChange).toHaveBeenCalledWith(true);
  expect(onBusyChange).toHaveBeenCalledWith(false);
 });
 it("automatically opens a matching folder only on initial load",async()=>{
  mocks.fetch.mockImplementation((_id:string,path:string)=>
   Promise.resolve(path==="Образы"?folder:{...root,suggested_folder:"Образы"}));
  view();
  await screen.findByText("reference.png");
  expect(mocks.fetch).toHaveBeenCalledWith("task-1","",0,"");
  expect(mocks.fetch).toHaveBeenCalledWith("task-1","Образы",0,"");
  fireEvent.click(screen.getByRole("button",{name:"Библиотека"}));
  await screen.findByRole("button",{name:"Образы"});
  await waitFor(()=>expect(mocks.fetch).toHaveBeenCalledTimes(3));
  expect(mocks.fetch.mock.calls.map(call=>call[1])).toEqual(["","Образы",""]);
 });
 it("opens Russian-named folder using its original Storage path and shows Russian breadcrumbs",async()=>{
  mocks.fetch.mockImplementation((_id:string,path:string)=>Promise.resolve(
   path==="Dress"?
    {...folder,folder:"Dress",breadcrumbs:[{path:"Dress",name:"Платье"}],
     folders:[],files:[{...item,name:"Платье.jpg",path:"Dress/qq.jpg"}]}:
    {...root,folders:[{type:"folder",name:"Платье",path:"Dress",storage_name:"Dress"}],
     suggested_folder:"Dress"}
  ));
  view();
  expect(await screen.findByText("Платье.jpg")).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Платье"})).toBeInTheDocument();
  expect(screen.queryByText("Dress")).not.toBeInTheDocument();
  expect(mocks.fetch).toHaveBeenCalledWith("task-1","",0,"");
  expect(mocks.fetch).toHaveBeenCalledWith("task-1","Dress",0,"");
  fireEvent.click(screen.getByRole("button",{name:"Библиотека"}));
  expect(await screen.findByRole("button",{name:"Платье"})).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Платье"}));
  expect(await screen.findByText("Платье.jpg")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Выбрать Платье.jpg"}));
  fireEvent.click(screen.getByRole("button",{name:"Добавить выбранные (1)"}));
  await waitFor(()=>expect(mocks.attach).toHaveBeenCalledWith("task-1",["Dress/qq.jpg"]));
 });
 it("remains at root when there is no category folder",async()=>{
  mocks.fetch.mockResolvedValue({...root,suggested_folder:null});
  view();
  await screen.findByRole("button",{name:"Образы"});
  expect(mocks.fetch).toHaveBeenCalledTimes(1);
 });
 it("ignores a suggested folder absent from the returned Storage folder list",async()=>{
  mocks.fetch.mockResolvedValue({...root,suggested_folder:"Missing"});
  view();
  await screen.findByRole("button",{name:"Образы"});
  expect(mocks.fetch).toHaveBeenCalledTimes(1);
 });
 it("shows a Russian filename from the catalog but imports by Storage key",async()=>{
  mocks.fetch.mockImplementation((_taskId:string,path:string)=>
   Promise.resolve(path==="Образы"?{...folder,files:[{...item,
    name:"Фото для стилиста.png",storage_name:"reference.png"}]}:root));
  view();
  fireEvent.click(await screen.findByText("Образы"));
  expect(await screen.findByText("Фото для стилиста.png")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Выбрать Фото для стилиста.png"}));
  fireEvent.click(screen.getByRole("button",{name:"Добавить выбранные (1)"}));
  await waitFor(()=>expect(mocks.attach).toHaveBeenCalledWith("task-1",["Образы/reference.png"]));
 });
 it("matches the attached-photo cards without mixing preview and selection",async()=>{
  view();
  fireEvent.click(await screen.findByText("Образы"));
  await screen.findByText("reference.png");
  fireEvent.click(screen.getByRole("button",{name:"Плитка"}));
  const card=screen.getByTestId("stylist-library-photo-card");
  expect(card).toHaveClass("rounded-2xl","p-2.5","bg-card");
  expect(card.querySelector('button[aria-pressed] [aria-hidden="true"]')).toBeNull();
  expect(card.querySelector(".aspect-\\[3\\/2\\]")).not.toBeNull();
  const preview=screen.getByRole("button",{name:"Просмотреть фото reference.png"});
  expect(preview).toBeEnabled();
  fireEvent.click(preview);
  expect(screen.getByRole("button",{name:"Добавить выбранные (0)"})).toBeDisabled();
  expect(screen.getByRole("button",{name:"Закрыть просмотр"})).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Закрыть просмотр"}));
  fireEvent.click(screen.getByRole("button",{name:"Выбрать reference.png"}));
  expect(card).toHaveAttribute("data-selected","true");
  expect(card).toHaveClass("border-primary","ring-2","ring-primary/60");
  expect(screen.getByRole("button",{name:"Добавить выбранные (1)"})).toBeEnabled();
  fireEvent.click(screen.getByRole("button",{name:"Снять выбор reference.png"}));
  expect(card).toHaveAttribute("data-selected","false");
  expect(card).toHaveClass("border-border/80");
  expect(card).not.toHaveClass("ring-2");
 });
 it("keeps the library photo tile when its URL points to a missing file",async()=>{
  view();
  fireEvent.click(await screen.findByText("Образы"));
  await screen.findByText("reference.png");
  fireEvent.click(screen.getByRole("button",{name:"Плитка"}));
  const card=screen.getByTestId("stylist-library-photo-card");
  fireEvent.error(card.querySelector("img")!);
  expect(card).toBeInTheDocument();
  expect(within(card).getByRole("status",{name:"Ошибка загрузки фотографии"})).toBeInTheDocument();
 });
 it("shows the same fallback when no signed preview URL is available",async()=>{
  mocks.fetch.mockImplementation((_id:string,path:string)=>Promise.resolve(
   path==="Образы"?{...folder,files:[{...item,preview_url:null}]}:root));
  view();
  fireEvent.click(await screen.findByText("Образы"));
  await screen.findByText("reference.png");
  fireEvent.click(screen.getByRole("button",{name:"Плитка"}));
  expect(screen.getByTestId("stylist-library-photo-card")).toBeInTheDocument();
  expect(screen.getByRole("status",{name:"Ошибка загрузки фотографии"})).toBeInTheDocument();
 });
 it("does not let the user exceed the current gallery cap",async()=>{
  view(0);
  fireEvent.click(await screen.findByText("Образы"));
  await screen.findByText("reference.png");
  fireEvent.click(screen.getByRole("button",{name:"Выбрать reference.png"}));
  expect(screen.getByRole("button",{name:"Добавить выбранные (0)"})).toBeDisabled();
  expect(mocks.warning).toHaveBeenCalled();
  expect(mocks.attach).not.toHaveBeenCalled();
 });
 it("keeps the original upload form inert when the library body is present",()=>{
  const upload=vi.fn();
  render(<FileDropzone galleryTitle="Референсы стилиста" galleryCount={0}
   onFiles={upload} hideTrigger disabled
   galleryToolbar={<button type="button">Из хранилища</button>}
   galleryPanel={<div>Проводник библиотеки</div>}/>);
  const zone=screen.getByRole("group",{name:"Зона фотографий: Референсы стилиста"});
  fireEvent.click(zone);
  expect(screen.getByText("Проводник библиотеки")).toBeInTheDocument();
  expect(screen.getByLabelText("Выбрать файлы для загрузки")).toBeDisabled();
  expect(upload).not.toHaveBeenCalled();
 });
});