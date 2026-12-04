// @vitest-environment jsdom
import type { ReactNode } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { CreateTaskDialog } from "@/components/tasks/create-task-dialog";

const mocks=vi.hoisted(()=>({
 toastError:vi.fn(),
 navigate:vi.fn(),
 createTask:vi.fn(),
 createTaskWithDraft:vi.fn(),
 suggest:vi.fn(),
}));
vi.mock("@/lib/toast",()=>({toast:{
 error:mocks.toastError,success:vi.fn(),warning:vi.fn(),
}}));
vi.mock("@tanstack/react-router",async original=>{
 const actual=await original<typeof import("@tanstack/react-router")>();
 return {...actual,useNavigate:()=>mocks.navigate};
});
vi.mock("@/lib/api",async original=>{
 const actual=await original<typeof import("@/lib/api")>();
 return {...actual,createTask:mocks.createTask,createTaskWithDraft:mocks.createTaskWithDraft,searchCatalogProducts:mocks.suggest};
});
vi.mock("@/hooks/use-data",()=>({useCategories:()=>({
 isPending:false,error:null,refetch:vi.fn(),
 list:[{
  id:"category-1",name:"Фотографии",route:"testing",deadline_days:2,active:true,
 },{
  id:"category-2",name:"Воронка для ГФ",route:"design",deadline_days:3,active:true,
 }],
 map:new Map([["category-1",{
  id:"category-1",name:"Фотографии",route:"testing",deadline_days:2,active:true,
 }],["category-2",{
  id:"category-2",name:"Воронка для ГФ",route:"design",deadline_days:3,active:true,
 }]]),
})}));
// A simple select makes the category choice deterministic in jsdom.
vi.mock("@/components/ui/select",async()=>{
 const {createContext,useContext}=await import("react");
 const SelectionContext=createContext<(value:string)=>void>(()=>{});
 return {
  Select:({children,onValueChange}:{children:ReactNode;onValueChange:(value:string)=>void})=><SelectionContext.Provider value={onValueChange}>{children}</SelectionContext.Provider>,
  SelectTrigger:({children}:{children:ReactNode})=><div>{children}</div>,
  SelectValue:({placeholder}:{placeholder?:string})=><span>{placeholder}</span>,
  SelectContent:({children}:{children:ReactNode})=><div>{children}</div>,
  SelectItem:({children,value}:{children:ReactNode;value:string})=>{
   const change=useContext(SelectionContext);
   return <button type="button" onClick={()=>change(value)}>{children}</button>;
  },
 };
});
vi.mock("@/components/tasks/upload",()=>({
 FileDropzone:({children}: {children?:ReactNode})=><div>{children}</div>,
 UploadProgressOverlay:()=>null,
 PHOTO_TILE_GRID_CLASS:"grid",
}));

afterEach(()=>{cleanup();mocks.toastError.mockClear();mocks.createTask.mockReset();
 mocks.createTaskWithDraft.mockClear();mocks.suggest.mockReset();});

describe("Create-task validation notifications",()=>{
 it("requires an article from the product catalog",()=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}>
   <CreateTaskDialog open onOpenChange={vi.fn()}/>
  </QueryClientProvider>);
  fireEvent.click(screen.getByRole("button",{name:"Создать заявку"}));
  expect(mocks.toastError).toHaveBeenCalledTimes(1);
  expect(mocks.toastError).toHaveBeenCalledWith("Выберите воронку");
  expect(mocks.createTask).not.toHaveBeenCalled();
  expect(mocks.createTaskWithDraft).not.toHaveBeenCalled();
  const alerts=screen.getAllByRole("alert").map(node=>node.textContent);
  expect(alerts).toEqual(["Выберите воронку","Укажите артикул"]);
  expect(document.querySelector('[data-slot="alert-description"]')).toBeNull();
 });

 it("creates a task when no manager references were attached",async()=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  const onOpenChange=vi.fn();
  mocks.createTask.mockResolvedValue({id:"task-1",number:42});
  mocks.suggest.mockResolvedValue([{id:"prod-1",article:"LD-42",
   product_url:"https://example.com/item",category:"Dress"}]);
  render(<QueryClientProvider client={client}>
   <CreateTaskDialog open onOpenChange={onOpenChange}/>
  </QueryClientProvider>);
  expect(screen.getByText("Воронка")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:/Фотографии ·/}));
  fireEvent.change(document.getElementById("ld")!,{target:{value:"LD-42"}});
  const option=await screen.findByRole("option",{name:/LD-42/});
  fireEvent.click(option);
  const productLink=document.getElementById("purl");
  expect(productLink).toHaveTextContent("https://example.com/item");
  expect(productLink?.tagName).toBe("OUTPUT");
  expect(document.querySelector('label[for="purl"] [role="img"]')).toBeNull();
  expect(screen.getByText("Категория товара: Dress")).toBeInTheDocument();
  expect(productLink).toHaveClass("pointer-events-none","select-none","cursor-default");
  expect(screen.queryByRole("textbox",{name:"Ссылка на товар"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Создать заявку"}));
  await waitFor(()=>expect(mocks.createTask).toHaveBeenCalledWith({
   category_id:"category-1",ld_article:"LD-42",description:"",priority:"Medium",
  }));
  expect(mocks.createTaskWithDraft).not.toHaveBeenCalled();
  await waitFor(()=>expect(onOpenChange).toHaveBeenCalledWith(false));
  expect(mocks.toastError).not.toHaveBeenCalled();
 });
 it("allows choosing a funnel independently of the product catalog category",async()=>{
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  mocks.createTask.mockResolvedValue({id:"task-2",number:43});
  mocks.suggest.mockResolvedValue([{id:"prod-1",article:"LD-42",
   product_url:"https://example.com/item",category:"Dress"}]);
  render(<QueryClientProvider client={client}>
   <CreateTaskDialog open onOpenChange={vi.fn()}/>
  </QueryClientProvider>);
  fireEvent.click(screen.getByRole("button",{name:/Воронка для ГФ ·/}));
  fireEvent.change(document.getElementById("ld")!,{target:{value:"LD-42"}});
  fireEvent.click(await screen.findByRole("option",{name:/LD-42/}));
  fireEvent.click(screen.getByRole("button",{name:"Создать заявку"}));
  await waitFor(()=>expect(mocks.createTask).toHaveBeenCalledWith({
   category_id:"category-2",ld_article:"LD-42",description:"",priority:"Medium",
  }));
 });
});
