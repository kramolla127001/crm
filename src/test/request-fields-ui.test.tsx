// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {FieldEditor,validFieldValue} from "@/components/requests/request-fields";
import type {RequestField,RequestFieldsPage} from "@/lib/api/requests";
afterEach(cleanup);
const page:RequestFieldsPage={revision:"9007199254740993",items:[
 {key:"amount",label:"Бюджет",kind:"decimal",options:[],value:null,editable:true},
 {key:"done",label:"Готово",kind:"boolean",options:[],value:null,editable:true},
 {key:"note",label:"Примечание",kind:"text",options:[],value:"read-only",editable:false},
]};
describe("typed field form",()=>{
 it("preserves exact decimal and false values; sends changed fields only",()=>{
  const save=vi.fn(),dirty=vi.fn();
  render(<FieldEditor page={page} disabled={false} onSave={save} onDirty={dirty}/>);
  expect(screen.getByLabelText("Примечание")).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Бюджет"),{target:{value:"9007199254740993.125"}});
  fireEvent.change(screen.getByLabelText("Готово"),{target:{value:"false"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить поля"}));
  expect(save).toHaveBeenCalledExactlyOnceWith({amount:"9007199254740993.125",done:false});
  expect(dirty).toHaveBeenLastCalledWith(true);
 });
 it("blocks malformed numbers and permits discard",()=>{
  const save=vi.fn(),dirty=vi.fn();render(<FieldEditor page={page} disabled={false} onSave={save} onDirty={dirty}/>);
  fireEvent.change(screen.getByLabelText("Бюджет"),{target:{value:"1e6"}});
  expect(screen.getByRole("button",{name:"Сохранить поля"})).toBeDisabled();
  fireEvent.click(screen.getByRole("button",{name:"Отменить изменения"}));
  expect(dirty).toHaveBeenLastCalledWith(false);expect(save).not.toHaveBeenCalled();
 });
 it("renders sections and help only for fields present in the authorized projection",()=>{
  const grouped:RequestFieldsPage={...page,items:page.items.map((f,i)=>({...f,section:i===2?"Результаты":"Финансы",...(i===0?{help_text:"Введите сумму без округления"}:{})}))};
  const save=vi.fn();render(<FieldEditor page={grouped} disabled={false} onSave={save} onDirty={vi.fn()}/>);
  expect(screen.getByRole("heading",{name:"Финансы"})).toBeInTheDocument();
  expect(screen.getByRole("heading",{name:"Результаты"})).toBeInTheDocument();
  expect(screen.getByLabelText("Бюджет")).toHaveAccessibleDescription("Введите сумму без округления");
  expect(screen.getByLabelText("Примечание")).toBeDisabled();
  expect(screen.queryByRole("heading",{name:"Скрытая секция"})).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Бюджет"),{target:{value:"0"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить поля"}));
  expect(save).toHaveBeenCalledWith({amount:"0"});
 });
 it("switches authorized tabs and preserves edits across them",()=>{
  const grouped:RequestFieldsPage={...page,items:page.items.map((f,i)=>({...f,tab_id:i===0?"finance":"result",tab_label:i===0?"Финансы":"Результаты",section_id:"section_"+i,section:"Одно название"}))};
  const save=vi.fn();render(<FieldEditor page={grouped} disabled={false} onSave={save} onDirty={vi.fn()}/>);
  expect(screen.getAllByRole("heading",{name:"Одно название"})).toHaveLength(3);
  fireEvent.click(screen.getByRole("button",{name:"Финансы"}));
  expect(screen.queryByLabelText("Готово")).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Бюджет"),{target:{value:"42"}});
  fireEvent.click(screen.getByRole("button",{name:"Результаты"}));
  fireEvent.change(screen.getByLabelText("Готово"),{target:{value:"false"}});
  fireEvent.click(screen.getByRole("button",{name:"Все поля"}));
  expect(screen.getByLabelText("Бюджет")).toHaveValue("42");
  expect(screen.queryByRole("button",{name:"Скрытая вкладка"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Сохранить поля"}));
  expect(save).toHaveBeenCalledWith({amount:"42",done:false});
 });
 it("validates calendar dates and selected options",()=>{
  const date:RequestField={key:"d",label:"Date",kind:"date",options:[],value:null,editable:true};
  expect(validFieldValue(date,"2028-02-29")).toBe(true);expect(validFieldValue(date,"2026-02-29")).toBe(false);
  expect(validFieldValue({...date,kind:"select",options:[{id:"a",label:"A"}]},"b")).toBe(false);
 });
});
