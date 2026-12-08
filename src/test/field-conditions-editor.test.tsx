// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {useState} from "react";
import {FieldConditionsEditor} from "@/components/processes/field-conditions-editor";
import type {FieldCondition,FieldDefinition} from "@/lib/api/processes";
afterEach(cleanup);
const fields:FieldDefinition[]=[
 {key:"budget",label:"Бюджет",kind:"decimal",options:[],view_roles:[],edit_roles:[]},
 {key:"reviewed",label:"Проверено",kind:"boolean",options:[],view_roles:[],edit_roles:[]},
 {key:"category",label:"Категория",kind:"select",options:[{id:"a",label:"Вариант А"},{id:"b",label:"Вариант Б"}],view_roles:[],edit_roles:[]}
];
function Editor({changed}:{changed:(value:FieldCondition[])=>void}){
 const [conditions,setConditions]=useState<FieldCondition[]>([]);
 return <FieldConditionsEditor fields={fields} conditions={conditions} readOnly={false} onChange={next=>{setConditions(next);changed(next);}}/>;
}
describe("typed field condition editor",()=>{
 it("configures exact decimal interval and changes operand type safely",()=>{
  const changed=vi.fn();render(<Editor changed={changed}/>);
  fireEvent.click(screen.getByRole("button",{name:"Добавить условие"}));
  fireEvent.change(screen.getByLabelText("Операция условия 1"),{target:{value:"between"}});
  fireEvent.change(screen.getByLabelText("Нижняя граница"),{target:{value:"9007199254740993.125"}});
  fireEvent.change(screen.getByLabelText("Верхняя граница"),{target:{value:"9007199254740993.126"}});
  expect(changed).toHaveBeenLastCalledWith([{field_key:"budget",op:"between",value:"9007199254740993.125",upper:"9007199254740993.126"}]);
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Поле условия 1"),{target:{value:"reviewed"}});
  expect(changed).toHaveBeenLastCalledWith([{field_key:"reviewed",op:"present"}]);
  fireEvent.change(screen.getByLabelText("Операция условия 1"),{target:{value:"eq"}});
  expect(changed).toHaveBeenLastCalledWith([{field_key:"reviewed",op:"eq",value:false}]);
 });
 it("requires nonempty list and permits explicit deletion only",()=>{
  const changed=vi.fn();render(<Editor changed={changed}/>);
  fireEvent.click(screen.getByRole("button",{name:"Добавить условие"}));
  fireEvent.change(screen.getByLabelText("Поле условия 1"),{target:{value:"category"}});
  fireEvent.change(screen.getByLabelText("Операция условия 1"),{target:{value:"in"}});
  expect(screen.getByRole("alert")).toBeInTheDocument();
  fireEvent.click(screen.getByLabelText("Вариант А"));
  expect(changed).toHaveBeenLastCalledWith([{field_key:"category",op:"in",value:["a"]}]);
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Удалить условие"}));
  expect(changed).toHaveBeenLastCalledWith([]);
 });
 it("published rules are read-only",()=>{
  const changed=vi.fn();
  render(<FieldConditionsEditor fields={fields} conditions={[{field_key:"reviewed",op:"eq",value:false}]} readOnly onChange={changed}/>);
  expect(screen.getByLabelText("Операция условия 1")).toBeDisabled();
  expect(screen.getByLabelText("Значение условия 1")).toBeDisabled();
  expect(screen.queryByRole("button",{name:"Удалить условие"})).not.toBeInTheDocument();
  expect(changed).not.toHaveBeenCalled();
 });
});
