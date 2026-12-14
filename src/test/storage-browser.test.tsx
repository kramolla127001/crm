// @vitest-environment jsdom
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {StorageBrowser} from "@/components/storage/storage-browser";
import {canViewStylistStorage} from "@/lib/permissions";
import type {Profile} from "@/lib/types";

const mocks=vi.hoisted(()=>({fetch:vi.fn(),attach:vi.fn()}));
vi.mock("@/lib/api",async(importActual)=>{
 const actual=await importActual<typeof import("@/lib/api")>();
 return {...actual,fetchStylistStorage:mocks.fetch,attachStylistLibraryPhotos:mocks.attach};
});
const root={ok:true,folder:"",offset:0,has_more:false,files:[],
 folders:[{type:"folder",path:"Dress",storage_name:"Dress",name:"Платье"}]};
const photo={type:"file",path:"Dress/a.jpg",name:"Образ.jpg",
 size:1024,mime_type:"image/jpeg",updated_at:"2026-11-30T10:00:00Z",
 preview_url:"https://example.test/signed.jpg"};
const inside={ok:true,folder:"Dress",offset:0,has_more:false,folders:[],
 breadcrumbs:[{path:"Dress",name:"Платье"}],files:[photo]};
function mount(){
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 return render(<QueryClientProvider client={client}><StorageBrowser/></QueryClientProvider>);
}
beforeEach(()=>{
 vi.clearAllMocks();
 mocks.fetch.mockImplementation((folder:string)=>Promise.resolve(folder==="Dress"?inside:root));
});
afterEach(cleanup);

describe("Standalone stylist Storage access",()=>{
 const actor=(role:string,permissions:string[],active=true)=>
  ({id:"employee",role,permissions,active} as Profile);
 it("uses a dedicated grant, not the task gallery import permission",()=>{
  expect(canViewStylistStorage(actor("custom",["storage.view"]))).toBe(true);
  expect(canViewStylistStorage(actor("stylist",["files.use_stylist_library"]))).toBe(false);
  expect(canViewStylistStorage(actor("custom",["storage.view"],false))).toBe(false);
  expect(canViewStylistStorage(actor("superuser",[]))).toBe(false);
  expect(canViewStylistStorage(actor("superuser",["*"]))).toBe(true);
 });
 it("shows Russian folder names and previews files without import controls",async()=>{
  mount();
  const sidebar=screen.getByRole("complementary",{name:"Папки хранилища"});
  fireEvent.click(await within(sidebar).findByRole("button",{name:"Платье"}));
  const imageButton=await screen.findByRole("button",{name:"Открыть фото Образ.jpg"});
  expect(mocks.fetch).toHaveBeenCalledWith("Dress",0,"");
  expect(screen.getByRole("button",{name:"Платье",current:"location"})).toBeInTheDocument();
  fireEvent.click(imageButton);
  expect(await screen.findByRole("dialog")).toBeInTheDocument();
  expect(screen.getByText(/Dress\/a.jpg/)).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:/Добавить выбранные/})).not.toBeInTheDocument();
  expect(mocks.attach).not.toHaveBeenCalled();
 });
 it("does not automatically jump into a task-linked category folder",async()=>{
  mount();
  const sidebar=screen.getByRole("complementary",{name:"Папки хранилища"});
  await within(sidebar).findByRole("button",{name:"Платье"});
  await waitFor(()=>expect(mocks.fetch).toHaveBeenCalledWith("",0,""));
  expect(mocks.fetch).not.toHaveBeenCalledWith("Dress",0,"");
 });
});
