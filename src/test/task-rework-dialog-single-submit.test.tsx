// @vitest-environment jsdom
import {useState} from "react";
import {act,cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {CommandDialog} from "@/components/tasks/detail/command-dialog";
import {taskCommandDialogKey} from "@/lib/task-command-dialog-key";
import type {TaskAction} from "@/lib/types";

afterEach(cleanup);

function deferred(){
 let resolve!:()=>void;
 const promise=new Promise<void>(r=>{resolve=r;});
 return {promise,resolve};
}

describe("Rework reason dialog lifecycle",()=>{
 it("keeps the reason in a single dialog through a review-cycle refresh and closes after confirmation",async()=>{
  const pending=deferred(),submitted=vi.fn(),onClose=vi.fn();
  function Harness({cycle}:{cycle:number}){
   const [action,setAction]=useState<TaskAction|null>("reject_ai");
   const [role,setRole]=useState<"stylist"|"manager"|null>("manager");
   return <>
    <output data-testid="review-cycle">{cycle}</output>
    <CommandDialog
     key={taskCommandDialogKey("task-1",action,role,null)}
     title="Отправить на доработку"
     open={action==="reject_ai"}
     onOpenChange={open=>{if(!open){setAction(null);setRole(null);onClose();}}}
     fields={[{name:"reason",label:"Причина доработки",type:"textarea",required:true}]}
     onSubmit={async values=>{
      submitted(values);
      await pending.promise;
      // Production closes before clearing reviewer state and refetching.
      setAction(null);
      setRole(null);
     }}
    />
   </>;
  }
  const {rerender}=render(<Harness cycle={1}/>);
  const reason=screen.getByRole("textbox",{name:/Причина доработки/});
  fireEvent.change(reason,{target:{value:"Исправить освещение"}});
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  await waitFor(()=>expect(submitted).toHaveBeenCalledOnce());
  rerender(<Harness cycle={2}/>);
  expect(screen.getAllByRole("dialog")).toHaveLength(1);
  expect(screen.getByRole("textbox",{name:/Причина доработки/})).toBe(reason);
  expect(reason).toHaveValue("Исправить освещение");
  await act(async()=>{pending.resolve();});
  expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  expect(submitted).toHaveBeenCalledOnce();
  expect(onClose).toHaveBeenCalledOnce();
 });
 it("keeps the key stable during cycle changes but changes it for a new action",()=>{
  const key=taskCommandDialogKey("task-1","reject_design",null,null);
  expect(key).toBe(taskCommandDialogKey("task-1","reject_design",null,null));
  expect(key).not.toBe(taskCommandDialogKey("task-1","approve_design",null,null));
  expect(key).not.toBe(taskCommandDialogKey("task-2","reject_design",null,null));
  expect(taskCommandDialogKey("task-1","reject_ai","stylist",null))
   .not.toBe(taskCommandDialogKey("task-1","reject_ai","manager",null));
 });
});
