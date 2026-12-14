// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {useState} from "react";
import {FormLayoutEditor} from "@/components/processes/form-layout-editor";
import type {FieldDefinition,FormLayout,ProcessStage} from "@/lib/api/processes";
afterEach(cleanup);
const roles=[{slug:"operator",name:"Оператор"},{slug:"lead",name:"Руководитель"}];
const stages:ProcessStage[]=[{id:"start",name:"Начало",is_initial:true,is_terminal:false},{id:"work",name:"Работа",is_initial:false,is_terminal:false}];
const fields:FieldDefinition[]=[
 {key:"budget",label:"Бюджет",kind:"decimal",options:[],view_roles:["operator","lead"],edit_roles:["operator"]},
 {key:"private_note",label:"Закрытое поле",kind:"text",options:[],view_roles:["lead"],edit_roles:["lead"]},
];
const initial:FormLayout={detail:[{id:"fin",label:"Финансы",sections:[{id:"sec",label:"Расчёт",field_keys:["budget"]}]},{id:"private",label:"Закрытая вкладка",sections:[{id:"secret",label:"Закрытая секция",field_keys:["private_note"]}]}]};
function Editor({changed}:{changed:(value:FormLayout)=>void}){
 const [layout,setLayout]=useState(initial);
 return <FormLayoutEditor layout={layout} fields={fields} roles={roles} stages={stages} readOnly={false} onChange={next=>{setLayout(next);changed(next);}}/>;
}
describe("explicit form layout editor",()=>{
 it("previews the complete layout as the owner without granting employee access",()=>{
  render(<Editor changed={vi.fn()}/>);
  expect(screen.getByRole("heading",{name:"Финансы"})).toBeInTheDocument();
  expect(screen.queryByLabelText("Роль для просмотра")).not.toBeInTheDocument();
  expect(screen.getByText(/Персональные права сотрудника задаются в настройках доски/)).toBeInTheDocument();
  expect(screen.getByRole("heading",{name:"Закрытая вкладка"})).toBeInTheDocument();
  expect(screen.getByLabelText("Закрытое поле")).toBeDisabled();
 });
 it("deletes placement without deleting fields and edits creation separately",()=>{
  const changed=vi.fn();render(<Editor changed={changed}/>);
  fireEvent.click(screen.getAllByRole("button",{name:"Удалить секцию"})[0]!);
  expect(changed).toHaveBeenLastCalledWith({...initial,detail:[{...initial.detail![0],sections:[]},initial.detail![1]]});
  expect(screen.getByLabelText("Бюджет")).toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Форма"),{target:{value:"create"}});
  fireEvent.click(screen.getByLabelText("Использовать отдельную компоновку вкладок"));
  fireEvent.click(screen.getByRole("button",{name:"Добавить вкладку"}));
  expect(changed).toHaveBeenLastCalledWith(expect.objectContaining({create:[expect.objectContaining({label:"Новая вкладка",sections:[]})]}));
 });
});
