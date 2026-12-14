// @vitest-environment jsdom
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {StorageBrowser} from "@/components/storage/storage-browser";
import {canManageStylistStorage} from "@/lib/permissions";
import {validateStylistStorageFolderName,validateStylistStorageImage} from "@/lib/stylist-storage-write";
import {libraryFolderNameIsValid,libraryFileNameIsValid} from "../../supabase/functions/crm-gateway/stylist-library-paths";
import type {Profile} from "@/lib/types";

const mocks=vi.hoisted(()=>({
 fetch:vi.fn(),mkdir:vi.fn(),upload:vi.fn(),success:vi.fn(),error:vi.fn(),
}));
vi.mock("@/lib/api",async(importActual)=>{
 const actual=await importActual<typeof import("@/lib/api")>();
 return {...actual,fetchStylistStorage:mocks.fetch,
  createStylistStorageFolder:mocks.mkdir,uploadStylistStorageFile:mocks.upload};
});
vi.mock("@/lib/toast",()=>({toast:{success:mocks.success,error:mocks.error,warning:vi.fn()}}));
const root={ok:true,can_manage:true,folder:"",offset:0,has_more:false,files:[],
 folders:[{type:"folder",path:"Dress",storage_name:"Dress",name:"Платье"}]};
const child={ok:true,can_manage:true,folder:"Dress",offset:0,has_more:false,files:[],
 breadcrumbs:[{path:"Dress",name:"Платье"}],folders:[]};
function mount(canManage:boolean){
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}>
  <StorageBrowser canManage={canManage} userId="employee"/>
 </QueryClientProvider>);
 return client;
}
beforeEach(()=>{
 vi.clearAllMocks();
 window.sessionStorage.setItem("crm-local-session",JSON.stringify({id:"employee",login:"employee",token:"a".repeat(64),expiresAt:Date.now()+3600000}));
 mocks.fetch.mockImplementation((path:string)=>Promise.resolve(path==="Dress"?child:root));
 mocks.mkdir.mockImplementation((path:string,name:string)=>
  Promise.resolve({ok:true,path:path?path+"/"+name:name,name}));
 mocks.upload.mockResolvedValue({ok:true,path:"Dress/photo.jpg",catalog_synced:true});
});
afterEach(()=>{cleanup();window.sessionStorage.removeItem("crm-local-session");});

describe("Standalone Storage creation and uploads",()=>{
 const actor=(rights:string[],role="custom",active=true)=>
  ({id:"employee",role,permissions:rights,active} as Profile);
 it("requires separate view and manage grants",()=>{
  expect(canManageStylistStorage(actor(["storage.view"]))).toBe(false);
  expect(canManageStylistStorage(actor(["storage.manage"]))).toBe(false);
  expect(canManageStylistStorage(actor(["files.use_stylist_library"]))).toBe(false);
  expect(canManageStylistStorage(actor(["storage.view","storage.manage"]))).toBe(true);
  expect(canManageStylistStorage(actor(["storage.view","storage.manage"],"custom",false))).toBe(false);
  expect(canManageStylistStorage(actor([],"superuser"))).toBe(false);
  expect(canManageStylistStorage(actor(["*"],"superuser"))).toBe(true);
 });
 it("hides all write controls from a read-only employee",async()=>{
  mount(false);
  const sidebar=screen.getByRole("complementary",{name:"Папки хранилища"});
  await within(sidebar).findByRole("button",{name:"Платье"});
  expect(screen.queryByRole("button",{name:"Создать папку"})).not.toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Загрузить файлы"})).not.toBeInTheDocument();
  expect(screen.queryByLabelText("Выбрать фотографии для загрузки")).not.toBeInTheDocument();
 });
 it("creates an empty root folder with a Russian name",async()=>{
  mount(true);
  await screen.findByRole("button",{name:"Создать папку"});
  fireEvent.click(screen.getByRole("button",{name:"Создать папку"}));
  fireEvent.change(screen.getByLabelText("Название папки"),{target:{value:"Новая коллекция"}});
  const dialog=screen.getByRole("dialog");
  fireEvent.click(within(dialog).getByRole("button",{name:"Создать"}));
  await waitFor(()=>expect(mocks.mkdir).toHaveBeenCalledWith("","Новая коллекция"));
  await waitFor(()=>expect(mocks.success).toHaveBeenCalledWith("Папка создана"));
 });
 it("uploads multiple files to the opened folder",async()=>{
  mount(true);
  const sidebar=screen.getByRole("complementary",{name:"Папки хранилища"});
  fireEvent.click(await within(sidebar).findByRole("button",{name:"Платье"}));
  const first=new File(["png-bytes"],"A.png",{type:"image/png"});
  const second=new File(["jpeg-bytes"],"B.jpg",{type:"image/jpeg"});
  fireEvent.change(await screen.findByLabelText("Выбрать фотографии для загрузки"),
   {target:{files:[first,second]}});
  await waitFor(()=>expect(mocks.upload).toHaveBeenCalledTimes(2));
  expect(mocks.upload).toHaveBeenCalledWith("Dress",first);
  expect(mocks.upload).toHaveBeenCalledWith("Dress",second);
  await waitFor(()=>expect(mocks.success).toHaveBeenCalledWith("Загружено фотографий: 2"));
 });
 it("rejects unsupported files before network upload",async()=>{
  mount(true);
  await screen.findByRole("button",{name:"Загрузить файлы"});
  const file=new File(["hello"],"file.pdf",{type:"application/pdf"});
  fireEvent.change(screen.getByLabelText("Выбрать фотографии для загрузки"),
   {target:{files:[file]}});
  await waitFor(()=>expect(mocks.error).toHaveBeenCalled());
  expect(mocks.upload).not.toHaveBeenCalled();
 });
 it("validates folder names and image MIME extensions on both sides",()=>{
  for(const invalid of ["../docs",".emptyFolderPlaceholder","a/b","a\\b",""]){
   expect(validateStylistStorageFolderName(invalid)).not.toBeNull();
   expect(libraryFolderNameIsValid(invalid)).toBe(false);
  }
  expect(validateStylistStorageFolderName("Новые фото")).toBeNull();
  expect(libraryFolderNameIsValid("Новые фото")).toBe(true);
  expect(libraryFileNameIsValid("bad/name.png")).toBe(false);
  expect(validateStylistStorageImage({name:"photo.jpg",type:"image/jpeg",size:100})).toBeNull();
  expect(validateStylistStorageImage({name:"photo.jpg",type:"image/png",size:100})).not.toBeNull();
  expect(validateStylistStorageImage({name:"photo.png",type:"image/png",size:16*1024*1024})).not.toBeNull();
 });
});
