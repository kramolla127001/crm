// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,within} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {CreateTaskDialog} from "@/components/tasks/create-task-dialog";
import type {UploadItem} from "@/components/tasks/upload";

const mocks=vi.hoisted(()=>({
 queue:vi.fn(),remove:vi.fn(),retry:vi.fn(),
}));
vi.mock("@/components/tasks/create-task-upload",()=>({
 useCreationDraftUploads:()=>mocks.queue(),
}));
vi.mock("@/hooks/use-data",()=>({
 useCategories:()=>({list:[],map:new Map(),isPending:false,error:null}),
}));
vi.mock("@tanstack/react-router",async original=>{
 const actual=await original<typeof import("@tanstack/react-router")>();
 return {...actual,useNavigate:()=>vi.fn()};
});

afterEach(()=>{
 cleanup();
 vi.restoreAllMocks();
 mocks.queue.mockReset();
 mocks.remove.mockReset();
 mocks.retry.mockReset();
});

const draft=(stage:UploadItem["stage"]="done"):UploadItem=>({
 id:"draft-image-1",
 kind:"manager_reference",
 file:new File(["image"],"manager.png",{type:"image/png"}),
 name:"manager.png",size:5,stage,progress:stage==="done"?100:0,
 preview:"blob:manager-photo",
});

function mount(item:UploadItem){
 mocks.remove.mockResolvedValue(undefined);
 mocks.retry.mockResolvedValue(undefined);
 mocks.queue.mockReturnValue({
  items:[item],remove:mocks.remove,retry:mocks.retry,addFiles:vi.fn(),
  discard:vi.fn(),commit:vi.fn(),canSubmit:true,uploading:false,hasFailures:false,
  getDraftId:()=>null,
 });
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 return render(<QueryClientProvider client={client}>
  <CreateTaskDialog open onOpenChange={vi.fn()}/>
 </QueryClientProvider>);
}

describe("Draft photo action bar on the create-task form",()=>{
 it("downloads and removes an image directly below its thumbnail",()=>{
  mount(draft());
  const download=screen.getByRole("button",{name:"Скачать фото manager.png"});
  const remove=screen.getByRole("button",{name:"Удалить фото manager.png"});
  expect(download.closest("div.min-h-9")).not.toBeNull();
  expect(remove.closest("div.min-h-9")).toBe(download.closest("div.min-h-9"));
  const click=vi.spyOn(HTMLAnchorElement.prototype,"click").mockImplementation(()=>{});
  fireEvent.click(download);
  expect(click).toHaveBeenCalledOnce();
  fireEvent.click(remove);
  expect(mocks.remove).toHaveBeenCalledWith("draft-image-1");
 });
 it("keeps only navigation and rotation in the enlarged viewer",()=>{
  mount(draft());
  fireEvent.click(screen.getByRole("button",{name:"Просмотреть фото manager.png"}));
  const viewer=screen.getByRole("dialog",{name:"Просмотр изображения"});
  expect(within(viewer).getByRole("button",{name:"Повернуть вправо"})).toBeInTheDocument();
  expect(within(viewer).queryByRole("button",{name:"Скачать"})).not.toBeInTheDocument();
  expect(within(viewer).queryByRole("button",{name:"Удалить"})).not.toBeInTheDocument();
 });
 it("offers a retry action underneath a failed draft photo",()=>{
  mount(draft("error"));
  fireEvent.click(screen.getByRole("button",{name:"Повторить загрузку manager.png"}));
  expect(mocks.retry).toHaveBeenCalledWith("draft-image-1");
 });
});
