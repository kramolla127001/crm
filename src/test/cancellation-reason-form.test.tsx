// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {CommandForm} from "@/components/tasks/detail/command-dialog";
import {statusOverrideReasonFields} from "@/lib/status-override-reason";

vi.mock("@/lib/toast",()=>({toast:{error:vi.fn(),success:vi.fn()}}));
afterEach(()=>cleanup());

describe("Mandatory cancellation reasons",()=>{
 it("marks the reason field as required only when overriding into Cancelled",async()=>{
  const onSubmit=vi.fn().mockResolvedValue(undefined);
  const fields=[
   {name:"status",label:"Новый статус",type:"select" as const,
    options:[{value:"cancelled",label:"Отменено"},{value:"completed",label:"Завершено"}],
    defaultValue:"cancelled"},
   ...statusOverrideReasonFields(),
  ];
  render(<CommandForm fields={fields} onSubmit={onSubmit} onCancel={vi.fn()}/>);
  expect(screen.getByLabelText(/Причина отмены/)).toBeInTheDocument();
  expect(screen.queryByLabelText(/Причина изменения/)).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  expect(onSubmit).not.toHaveBeenCalled();
  fireEvent.change(screen.getByLabelText(/Причина отмены/),{target:{value:"Дубликат заявки"}});
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить"}));
  await waitFor(()=>expect(onSubmit).toHaveBeenCalledWith({
   status:"cancelled",reason:"Дубликат заявки",
  }));
 });
 it("keeps ordinary override reasons optional",()=>{
  const fields=statusOverrideReasonFields();
  expect(fields.find(f=>f.label==="Причина отмены")?.required).toBe(true);
  expect(fields.find(f=>f.label==="Причина изменения (необязательно)")?.required).toBeUndefined();
  expect(fields.find(f=>f.label==="Причина отмены")?.showIf?.({status:"completed"})).toBe(false);
  expect(fields.find(f=>f.label==="Причина отмены")?.showIf?.({status:"cancelled"})).toBe(true);
 });
});
