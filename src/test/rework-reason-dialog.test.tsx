// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {CommandForm} from "@/components/tasks/detail/command-dialog";
import {statusOverrideReasonFields} from "@/lib/status-override-reason";
import {aiRejectionFields} from "@/lib/ai-review";
import type {Field,Values} from "@/components/tasks/detail/command-dialog";
import {toast} from "@/lib/toast";

vi.mock("@/lib/toast",()=>({toast:{error:vi.fn()}}));
afterEach(()=>{cleanup();vi.clearAllMocks();});

describe("Required reason in rework action forms",()=>{
 const onSubmit=vi.fn(async (_values:Values)=>undefined);
 const renderReason=(fields:Field[])=>render(
  <CommandForm fields={fields} onSubmit={onSubmit} onCancel={vi.fn()}/>
 );
 it.each(["rework","design_rework"] as const)(
  "requires an explanation when manually returning to %s",(status)=>{
   renderReason([
    {name:"status",label:"Новый статус",type:"select",defaultValue:status,
     options:[{label:"Доработка",value:status}]},
    ...statusOverrideReasonFields(),
   ]);
   const input=screen.getByRole("textbox",{name:/Причина доработки/});
   expect(input).toBeInTheDocument();
   expect(screen.queryByText("Причина изменения (необязательно)")).not.toBeInTheDocument();
   fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
   expect(onSubmit).not.toHaveBeenCalled();
   expect(toast.error).toHaveBeenCalledWith(expect.stringContaining("Причина доработки"));
   fireEvent.change(input,{target:{value:"    "}});
   fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
   expect(onSubmit).not.toHaveBeenCalled();
   fireEvent.change(input,{target:{value:"Исправить цвет товара"}});
   fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
   return waitFor(()=>expect(onSubmit).toHaveBeenCalledWith(
    expect.objectContaining({status,reason:"Исправить цвет товара"})));
  });
 it("keeps a reason optional for unrelated manual status changes",()=>{
  renderReason([{name:"status",label:"Новый статус",type:"select",
   defaultValue:"in_progress",options:[{value:"in_progress",label:"В работе"}]},
   ...statusOverrideReasonFields()]);
  expect(screen.getByText("Причина изменения (необязательно)")).toBeInTheDocument();
  expect(screen.queryByText("Причина доработки")).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  return waitFor(()=>expect(onSubmit).toHaveBeenCalledWith(
   expect.objectContaining({status:"in_progress",reason:""})));
 });
 it("still requires reasons in standard AI review before submission",()=>{
  renderReason(aiRejectionFields({status:"review",current_cycle:2,stylist_reviewed_cycle:2}));
  const input=screen.getByRole("textbox",{name:/Причина доработки/});
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  expect(onSubmit).not.toHaveBeenCalled();
  fireEvent.change(input,{target:{value:"Перегенерировать фон"}});
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  return waitFor(()=>expect(onSubmit).toHaveBeenCalledWith(
   expect.objectContaining({reason:"Перегенерировать фон"})));
 });
 it("requires reasons for design rejection",()=>{
  renderReason([{name:"reason",label:"Причина доработки",type:"textarea",required:true,
   placeholder:"Опишите, что нужно исправить в выбранных макетах"}]);
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  expect(onSubmit).not.toHaveBeenCalled();
 });
});
