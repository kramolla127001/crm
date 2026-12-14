// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {useState} from "react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {BoardStageAccess} from "@/components/boards/board-stage-access";
import {gateway} from "@/lib/local-client";
import type {AclDetail,AclProfile} from "@/lib/api/personal-permissions";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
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
 it("does not grant legacy role access from the field editor",()=>{
  const changed=vi.fn();
  render(<Editor onChange={changed}/>);
  expect(screen.queryByLabelText("Настройка доступа на этапе")).not.toBeInTheDocument();
  expect(screen.getByText(/Доступ к ним задаётся персонально/)).toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Название поля"),{target:{value:"Сумма"}});
  expect(changed).toHaveBeenLastCalledWith([{...initial[0],label:"Сумма"}]);
 });
 it("configures independent creation layout without changing field rights",()=>{
  const changed=vi.fn();
  render(<Editor onChange={changed}/>);
  fireEvent.change(screen.getByLabelText("Секция карточки"),{target:{value:"Финансы"}});
  fireEvent.click(screen.getByLabelText("Наследовать секцию для создания"));
  fireEvent.change(screen.getByLabelText("Секция при создании"),{target:{value:"Регистрация"}});
  fireEvent.change(screen.getByLabelText("Порядок при создании"),{target:{value:"0"}});
  fireEvent.change(screen.getByLabelText("Подсказка к полю"),{target:{value:"Укажите точную сумму"}});
  expect(changed).toHaveBeenLastCalledWith([{...initial[0],detail_section:"Финансы",create_section:"Регистрация",create_position:0,help_text:"Укажите точную сумму"}]);
  fireEvent.click(screen.getByLabelText("Наследовать секцию для создания"));
  expect(changed).toHaveBeenLastCalledWith([{...initial[0],detail_section:"Финансы",create_section:null,create_position:0,help_text:"Укажите точную сумму"}]);
 });
 it("prevents mutations in a read-only field editor",()=>{
  const changed=vi.fn();
  render(<ProcessFieldsEditor fields={initial} roles={roles} stages={stages} readOnly onChange={changed}/>);
  expect(screen.getByLabelText("Название поля")).toBeDisabled();
  expect(screen.queryByRole("button",{name:"Добавить поле"})).not.toBeInTheDocument();
  expect(changed).not.toHaveBeenCalled();
 });
});
describe("personal Canvas field access",()=>{
 it("writes an explicit field rule for one column and one profile without role grants",async()=>{
  const revision="9007199254740993";
  const profile:AclProfile={id:"profile",kind:"member",name:null,employee_id:"employee",template_id:null,active:true,rules:[]};
  const empty={stage_rules:[],fields:[],transitions:[]};
  const data:AclDetail={configuration_revision:revision,configured:true,inherited_configured:false,versions:[{id:"version",name:"Board",version_no:1,current:true}],stages:stages.map(s=>({id:s.id,name:s.name})),field_definitions:[{key:"budget",label:"Бюджет"}],edges:[],rules:empty,inherited:empty};
  const mock=vi.mocked(gateway);mock.mockReset();
  mock.mockImplementation(async op=>op==="crm_board_acl_detail_get"?data as never:{configuration_revision:"9007199254740994"} as never);
  const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
  render(<QueryClientProvider client={client}><BoardStageAccess boardId="board" userId="owner" profile={profile} operations={[]} disabled={false} onSaved={vi.fn()} onClose={vi.fn()}/></QueryClientProvider>);
  fireEvent.click(await screen.findByRole("button",{name:"Поля"}));
  await waitFor(()=>expect(screen.getByLabelText("Колонка")).toBeEnabled());
  fireEvent.change(screen.getByLabelText("Колонка"),{target:{value:"work"}});
  fireEvent.change(screen.getByLabelText(/Бюджет/),{target:{value:"edit"}});
  fireEvent.change(screen.getByLabelText("Колонка"),{target:{value:"start"}});
  expect(screen.getByLabelText(/Бюджет/)).toHaveValue("inherit");
  fireEvent.change(screen.getByLabelText("Колонка"),{target:{value:"work"}});
  expect(screen.getByLabelText(/Бюджет/)).toHaveValue("edit");
  fireEvent.click(screen.getByRole("button",{name:"Сохранить права"}));
  await waitFor(()=>expect(mock).toHaveBeenCalledWith("crm_board_acl_detail_save",{board_id:"board",profile_id:"profile",version_id:"version",configuration_revision:revision,stage_rules:[],fields:[{stage_id:"work",field_key:"budget",access:"edit"}],transitions:[]}));
  expect(mock.mock.calls.every(([op])=>["crm_board_acl_detail_get","crm_board_acl_detail_save"].includes(op))).toBe(true);
 });
});
