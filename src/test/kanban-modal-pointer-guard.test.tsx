// @vitest-environment jsdom
import {type ReactNode,useState} from "react";
import {createPortal} from "react-dom";
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {KanbanBoard} from "@/components/tasks/kanban-board";
import type {Profile,Task} from "@/lib/types";

// A Radix dialog is portaled to document.body, but React's synthetic
// pointer events still bubble through the component that created the portal.
vi.mock("@tanstack/react-router",()=>({
 Link:({children,...props}:{children:ReactNode;[key:string]:unknown})=>
  <a href="#" draggable={props["draggable"] as boolean}
   aria-label={props["aria-label"] as string}>{children}</a>,
}));
vi.mock("@/components/tasks/task-card-menu",()=>({
 TaskCardMenu:({onConfirmOpenChange}:{onConfirmOpenChange?:(open:boolean)=>void})=>{
  const [open,setOpen]=useState(false);
  const change=(value:boolean)=>{setOpen(value);onConfirmOpenChange?.(value);};
  return <>
   <button type="button" onClick={()=>change(true)}>Открыть удаление</button>
   {open&&createPortal(<div data-testid="delete-confirmation-backdrop">
    <button type="button" onClick={()=>change(false)}>Закрыть удаление</button>
   </div>,document.body)}
  </>;
 },
}));

afterEach(cleanup);

const me={
 id:"admin",role:"superuser",active:true,full_name:"Admin",telegram:null,
} as Profile;
const task={
 id:"task-1",number:11,ld_article:"LD-11",priority:"Medium",
 status:"in_progress",creator_id:"admin",created_at:"2026-11-20T09:00:00Z",
 category:{name:"Category"},current_cycle:0,
} as Task;

function renderBoard(){
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}>
  <KanbanBoard tasks={[task]} columns={["creator.active","creator.review"]} archives={[]} me={me}
   onViewColumnAsTable={vi.fn()} onRequestTransition={vi.fn()}/>
 </QueryClientProvider>);
 return screen.getByRole("region",{name:/Доска заявок/}) as HTMLDivElement;
}

function openDeleteDialog(){fireEvent.click(screen.getByRole("button",{name:"Открыть удаление"}));}
function closeDeleteDialog(){fireEvent.click(screen.getByRole("button",{name:"Закрыть удаление"}));}

function mousePointer(target:Element,type:"pointerdown"|"pointermove",clientX:number){
 // jsdom does not implement PointerEvent; simulate the real native fields so
 // React's PointerEvent handler sees pointerType="mouse".
 const event=new MouseEvent(type,{bubbles:true,cancelable:true,button:0,buttons:1,clientX});
 Object.defineProperty(event,"pointerType",{value:"mouse"});
 fireEvent(target,event);
}

describe("Kanban pointer isolation from portaled delete dialog",()=>{
 it("does not pan the board when dragging the dialog backdrop",()=>{
  const board=renderBoard();
  openDeleteDialog();
  const backdrop=screen.getByTestId("delete-confirmation-backdrop");
  expect(board.contains(backdrop)).toBe(false);
  expect(board).toHaveAttribute("inert");
  expect(board).toHaveAttribute("aria-disabled","true");
  expect(board).toHaveClass("overflow-x-hidden");
  board.scrollLeft=120;
  mousePointer(backdrop,"pointerdown",300);
  mousePointer(backdrop,"pointermove",100);
  expect(board.scrollLeft).toBe(120);
 });

 it("still allows dragging the board itself",()=>{
  const board=renderBoard();
  board.scrollLeft=120;
  mousePointer(board,"pointerdown",300);
  mousePointer(board,"pointermove",100);
  expect(board.scrollLeft).toBe(320);
 });

 it("cancels an unfinished pan when pointer events arrive from a dialog portal",()=>{
  const board=renderBoard();
  board.scrollLeft=120;
  mousePointer(board,"pointerdown",300);
  openDeleteDialog();
  const backdrop=screen.getByTestId("delete-confirmation-backdrop");
  mousePointer(backdrop,"pointermove",100);
  mousePointer(board,"pointermove",80);
  expect(board.scrollLeft).toBe(120);
 });

 it("locks background pointer panning and card dragging until cancellation",()=>{
  const board=renderBoard();
  const card=screen.getByRole("link",{name:/Заявка №11/});
  expect(card).toHaveAttribute("draggable","true");
  board.scrollLeft=120;
  openDeleteDialog();
  expect(board).toHaveAttribute("inert");
  expect(board).toHaveAttribute("aria-disabled","true");
  expect(card).toHaveAttribute("draggable","false");
  mousePointer(board,"pointerdown",300);
  mousePointer(board,"pointermove",100);
  expect(board.scrollLeft).toBe(120);
  closeDeleteDialog();
  expect(board).not.toHaveAttribute("inert");
  expect(board).toHaveAttribute("aria-disabled","false");
  expect(board).not.toHaveClass("overflow-x-hidden");
  expect(card).toHaveAttribute("draggable","true");
  mousePointer(board,"pointerdown",300);
  mousePointer(board,"pointermove",100);
  expect(board.scrollLeft).toBe(320);
 });

});
