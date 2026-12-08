// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {useState} from "react";
import {ProcessFieldsEditor} from "@/components/processes/process-fields-editor";
import type {FieldDefinition,ProcessStage} from "@/lib/api/processes";

afterEach(cleanup);
const stages:ProcessStage[]=[
 {id:"start",name:"Начало",is_initial:true,is_terminal:false},
 {id:"work",name:"Расчёт",is_initial:false,is_terminal:false},
 {id:"done",name:"Готово",is_initial:false,is_terminal:true},
];
const roles=[{slug:"operator",name:"Оператор"}];
const initial:FieldDefinition[]=[{key:"budget",label:"Бюджет",kind:"decimal",options:[],view_roles:[],edit_roles:[]}];
function Editor({onChange}:{onChange:(fields:FieldDefinition[])=>void}){
 const [fields,setFields]=useState(initial);
 return <ProcessFieldsEditor fields={fields} roles={roles} stages={stages} readOnly={false} onChange={next=>{setFields(next);onChange(next);}}/>;
}
describe("stage field access editor",()=>{
 it("sets and removes an explicit override without changing base rights or another stage",()=>{
  const changed=vi.fn();
  render(<Editor onChange={changed}/>);
  const stage=screen.getByLabelText("Настройка доступа на этапе");
  fireEvent.change(stage,{target:{value:"work"}});
  const mode=screen.getByLabelText("Бюджет — Расчёт — Оператор");
  expect(mode).toHaveValue("inherit");
  fireEvent.change(mode,{target:{value:"edit"}});
  expect(changed).toHaveBeenLastCalledWith([{...initial[0],stage_access:[{stage_id:"work",role_slug:"operator",mode:"edit"}]}]);
  fireEvent.change(stage,{target:{value:"start"}});
  expect(screen.getByLabelText("Бюджет — Начало — Оператор")).toHaveValue("inherit");
  fireEvent.change(stage,{target:{value:"work"}});
  expect(screen.getByLabelText("Бюджет — Расчёт — Оператор")).toHaveValue("edit");
  fireEvent.change(screen.getByLabelText("Бюджет — Расчёт — Оператор"),{target:{value:"inherit"}});
  expect(changed).toHaveBeenLastCalledWith([{...initial[0],stage_access:[]}]);
 });
 it("shows configuration in a published version but prevents mutation",()=>{
  const changed=vi.fn();
  render(<ProcessFieldsEditor fields={initial} roles={roles} stages={stages} readOnly onChange={changed}/>);
  expect(screen.getByLabelText("Бюджет — Начало — Оператор")).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Настройка доступа на этапе"),{target:{value:"done"}});
  expect(screen.getByLabelText("Бюджет — Готово — Оператор")).toBeDisabled();
  expect(changed).not.toHaveBeenCalled();
 });
});
