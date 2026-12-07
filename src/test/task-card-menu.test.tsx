// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {TaskCardMenu} from "@/components/tasks/task-card-menu";
import {hasPermission} from "@/lib/permissions";
import type {Profile,Task} from "@/lib/types";

afterEach(cleanup);

const task={
 id:"task-one",number:54,ld_article:"Ld123113122",status:"in_progress",
 category_id:"category",priority:"High",
} as Task;
const superuser:Profile={
 id:"admin",role:"superuser",active:true,full_name:"Admin",telegram:null,
};
const worker:Profile={
 ...superuser,id:"staff",role:"creator",permissions:["tasks.view_own"],
};
const openMenu=()=>{
 const button=screen.getByRole("button",{name:"Действия с заявкой №54"});
 expect(button).toHaveAttribute("draggable","false");
 fireEvent.keyDown(button,{key:"Enter",code:"Enter"});
};

describe("Permanent deletion menu on Kanban card",()=>{
 it("opens the dropdown on the outer, right side of the card action trigger",async()=>{
  render(<TaskCardMenu task={task} me={superuser} onDelete={vi.fn()}/>);
  openMenu();
  const menu=await screen.findByRole("menu");
  expect(menu).toHaveAttribute("data-side","right");
  expect(screen.getByRole("menuitem",{name:"Удалить заявку"})).toBeInTheDocument();
 });

 it("keeps task deletion hidden behind an explicit action and irreversible confirmation",async()=>{
  const onDelete=vi.fn(async (_task:Task)=>undefined);
  render(<TaskCardMenu task={task} me={superuser} onDelete={onDelete}/>);
  expect(screen.queryByRole("alertdialog")).not.toBeInTheDocument();
  expect(onDelete).not.toHaveBeenCalled();
  openMenu();
  const item=await screen.findByRole("menuitem",{name:"Удалить заявку"});
  fireEvent.click(item);
  expect(screen.getByRole("alertdialog",{name:"Удалить заявку №54 навсегда?"})).toBeInTheDocument();
  expect(screen.getByText(/фотографиями, их версиями, комментариями, проверками и историей/)).toBeInTheDocument();
  expect(screen.getByText(/безвозвратно/)).toBeInTheDocument();
  expect(onDelete).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button",{name:"Отмена"}));
  expect(onDelete).not.toHaveBeenCalled();
 });
 it("requires second confirmation and passes the exact task for a permanent delete",async()=>{
  const onDelete=vi.fn(async (_task:Task)=>undefined);
  render(<TaskCardMenu task={task} me={superuser} onDelete={onDelete}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Удалить заявку"}));
  fireEvent.click(screen.getByRole("button",{name:"Удалить навсегда"}));
  await waitFor(()=>expect(onDelete).toHaveBeenCalledOnce());
  expect(onDelete).toHaveBeenCalledWith(task);
  await waitFor(()=>expect(screen.queryByRole("alertdialog")).not.toBeInTheDocument());
 });
 it("does not offer a usable delete action without tasks.delete",async()=>{
  const onDelete=vi.fn(async (_task:Task)=>undefined);
  render(<TaskCardMenu task={task} me={worker} onDelete={onDelete}/>);
  openMenu();
  const item=await screen.findByRole("menuitem",{name:"Удалить заявку"});
  expect(item).toHaveAttribute("aria-disabled","true");
  fireEvent.click(item);
  expect(screen.queryByRole("alertdialog")).not.toBeInTheDocument();
  expect(onDelete).not.toHaveBeenCalled();
 });
 it("allows a role to delete only when the dedicated permission is granted",()=>{
  expect(hasPermission(worker,"tasks.delete")).toBe(false);
  expect(hasPermission({...worker,permissions:["tasks.delete"]},"tasks.delete")).toBe(true);
  expect(hasPermission({...worker,active:false,permissions:["tasks.delete"]},"tasks.delete")).toBe(false);
  expect(hasPermission(superuser,"tasks.delete")).toBe(true);
 });
 it("keeps confirmation open when the backend fails, so the action can be retried",async()=>{
  const onDelete=vi.fn(async (_task:Task)=>{throw new Error("Storage unavailable");});
  render(<TaskCardMenu task={task} me={superuser} onDelete={onDelete}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Удалить заявку"}));
  fireEvent.click(screen.getByRole("button",{name:"Удалить навсегда"}));
  await waitFor(()=>expect(onDelete).toHaveBeenCalledOnce());
  expect(screen.getByRole("alertdialog",{name:"Удалить заявку №54 навсегда?"})).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Удалить навсегда"})).not.toBeDisabled();
 });
 it("opens a reason dialog for a role with only tasks.flag and stores trimmed text",async()=>{
  const onFlag=vi.fn(async (_task:Task,_reason:string|null)=>undefined);
  const flagger={...worker,permissions:["tasks.flag"]};
  const onConfirmOpenChange=vi.fn();
  render(<TaskCardMenu task={task} me={flagger} onDelete={vi.fn()}
   onFlag={onFlag} onConfirmOpenChange={onConfirmOpenChange}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Отметить задачу"}));
  expect(onConfirmOpenChange).toHaveBeenCalledWith(true);
  expect(screen.getByRole("dialog",{name:"Отметить задачу №54"})).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Отметить задачу"}));
  expect(onFlag).not.toHaveBeenCalled();
  fireEvent.change(screen.getByRole("textbox",{name:/Причина отметки/}),{
   target:{value:"   Срочно проверить артикул   "},
  });
  fireEvent.click(screen.getByRole("button",{name:"Отметить задачу"}));
  await waitFor(()=>expect(onFlag).toHaveBeenCalledWith(task,"Срочно проверить артикул"));
  await waitFor(()=>expect(onConfirmOpenChange).toHaveBeenLastCalledWith(false));
  expect(screen.queryByRole("dialog",{name:"Отметить задачу №54"})).not.toBeInTheDocument();
 });
 it("cancels a new flag without changing the task",async()=>{
  const onFlag=vi.fn();
  render(<TaskCardMenu task={task} me={superuser} onDelete={vi.fn()}
   onFlag={onFlag}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Отметить задачу"}));
  fireEvent.click(screen.getByRole("button",{name:"Отмена"}));
  expect(onFlag).not.toHaveBeenCalled();
 });
 it("allows a flagged task to be unmarked without touching its workflow status",async()=>{
  const onFlag=vi.fn(async (_task:Task,_reason:string|null)=>undefined);
  const marked={...task,is_flagged:true,flag_reason:"Проверить фотографии"} as Task;
  render(<TaskCardMenu task={marked} me={superuser}
   onFlag={onFlag} onDelete={vi.fn()}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Снять отметку"}));
  await waitFor(()=>expect(onFlag).toHaveBeenCalledExactlyOnceWith(marked,null));
  expect(screen.queryByRole("dialog",{name:/Отметить задачу/})).not.toBeInTheDocument();
 });
 it("does not grant the marker action through delete or status override rights",async()=>{
  const onFlag=vi.fn();
  render(<TaskCardMenu task={task}
   me={{...worker,permissions:["tasks.delete","tasks.status_override"]}}
   onFlag={onFlag} onDelete={vi.fn()}/>);
  openMenu();
  expect(screen.queryByRole("menuitem",{name:"Отметить задачу"})).not.toBeInTheDocument();
  expect(screen.getByRole("menuitem",{name:"Удалить заявку"})).toBeInTheDocument();
  expect(hasPermission(superuser,"tasks.flag")).toBe(true);
  expect(hasPermission({...worker,permissions:["tasks.flag"]},"tasks.flag")).toBe(true);
  expect(hasPermission(worker,"tasks.flag")).toBe(false);
 });
 it("notifies the Kanban board when confirmation opens and closes",async()=>{
  const onConfirmOpenChange=vi.fn();
  render(<TaskCardMenu task={task} me={superuser} onDelete={vi.fn()}
   onConfirmOpenChange={onConfirmOpenChange}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Удалить заявку"}));
  expect(onConfirmOpenChange).toHaveBeenCalledWith(true);
  fireEvent.click(screen.getByRole("button",{name:"Отмена"}));
  await waitFor(()=>expect(onConfirmOpenChange).toHaveBeenLastCalledWith(false));
 });

 it("releases the board lock if a card is removed while confirmation is displayed",async()=>{
  const onConfirmOpenChange=vi.fn();
  const view=render(<TaskCardMenu task={task} me={superuser} onDelete={vi.fn()}
   onConfirmOpenChange={onConfirmOpenChange}/>);
  openMenu();
  fireEvent.click(await screen.findByRole("menuitem",{name:"Удалить заявку"}));
  expect(onConfirmOpenChange).toHaveBeenCalledWith(true);
  view.unmount();
  expect(onConfirmOpenChange).toHaveBeenLastCalledWith(false);
 });

});
