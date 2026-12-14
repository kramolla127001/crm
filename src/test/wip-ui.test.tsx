// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import type {ReactNode} from "react";
import {RequestWipAudit} from "@/components/requests/request-wip-audit";
import {RequestActivity} from "@/components/requests/request-activity";
import {StageResponsibility} from "@/components/requests/stage-responsibility";
import {RequestHandoff} from "@/components/requests/request-handoff";
import {BoardWipSettings,BoardWipStatus} from "@/components/boards/board-wip-settings";
import {WorkflowWipSettings} from "@/components/processes/workflow-wip-settings";
import {gateway} from "@/lib/local-client";
import type {RequestDetail} from "@/lib/api/requests";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const mock=vi.mocked(gateway);
const revision="9007199254740993";
const page={access_revision:"17",revision,editable:true,next_offset:null,items:[{id:"u",name:"Assigned employee",assigned:true,can_add:false,can_be_responsible:true},{id:"v",name:"Second employee",assigned:true,can_add:false,can_be_responsible:true},{id:"blocked",name:"Unavailable employee",assigned:true,can_add:false,can_be_responsible:false},{id:"x",name:"Unassigned employee",assigned:false,can_add:true,can_be_responsible:false}]};
function setup(node:ReactNode){const client=new QueryClient({defaultOptions:{queries:{retry:false}}});return render(<QueryClientProvider client={client}>{node}</QueryClientProvider>);}
beforeEach(()=>{mock.mockReset();});
afterEach(cleanup);
describe("WIP user interfaces",()=>{
 it("selects only existing participants and requires explicit override reason",async()=>{
  mock.mockResolvedValue(page as never);const save=vi.fn();
  setup(<StageResponsibility accessRevision="17" userId="viewer" requestId="q" revision={revision} current={[]} required={false} canOverride={true} disabled={false} canAssign onSave={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Изменить ответственных"}));
  fireEvent.click(await screen.findByRole("checkbox",{name:"Assigned employee"}));
  fireEvent.click(screen.getByRole("checkbox",{name:"Second employee"}));
  expect(screen.queryByRole("checkbox",{name:"Unassigned employee"})).not.toBeInTheDocument();
  expect(screen.queryByRole("checkbox",{name:"Unavailable employee"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("checkbox",{name:/Запросить превышение/}));
  const button=screen.getByRole("button",{name:"Сохранить ответственных"});
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Причина превышения"),{target:{value:"Urgent"}});
  fireEvent.click(button);expect(save).toHaveBeenCalledWith(["u","v"],"Urgent");
 });
 it("blocks stale responsibility selection and hides mutation for viewers",async()=>{
  mock.mockResolvedValue({...page,revision:"2"} as never);const save=vi.fn();
  const view=setup(<StageResponsibility accessRevision="17" userId="viewer" requestId="q" revision={revision} current={[]} required={false} canOverride={true} disabled={false} canAssign onSave={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Изменить ответственных"}));
  await screen.findByText("Разрешения или заявка изменились. Обновите карточку.");
  expect(screen.queryByRole("button",{name:"Сохранить ответственных"})).not.toBeInTheDocument();expect(save).not.toHaveBeenCalled();
  view.unmount();setup(<StageResponsibility accessRevision="17" userId="viewer" requestId="q" revision={revision} current={[{id:"u",name:"Assigned employee",needs_review:false}]} required={false} disabled={false} canAssign={false} onSave={save}/>);
  expect(screen.queryByRole("button",{name:"Изменить ответственных"})).not.toBeInTheDocument();
 });
 it("sends a single confirmed handoff command",async()=>{
  mock.mockResolvedValue(page as never);const save=vi.fn();
  const value:RequestDetail={id:"q",number:"1",title:"Fixture",process_id:"p",process_name:"P",stage_id:"s",stage_name:"S",access_revision:"17",revision,terminal:false,description:"",priority:"normal",version_id:"v",can_edit_description:false,can_assign_responsible:true,stage_responsibles:[],stage_responsible_ids:[],transitions:[{to_stage_id:"next",name:"Review",can_handoff:true,can_assign_responsible:true,require_confirmation:true,blocked_reason:null}]};
  setup(<RequestHandoff userId="viewer" value={value} disabled={false} onHandoff={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Передать на следующий этап"}));
  fireEvent.change(screen.getByLabelText("Целевой этап"),{target:{value:"next"}});
  fireEvent.click(await screen.findByRole("checkbox",{name:"Assigned employee"}));
  fireEvent.click(screen.getByRole("checkbox",{name:"Second employee"}));
  expect(screen.queryByRole("checkbox",{name:"Unavailable employee"})).not.toBeInTheDocument();
  const button=screen.getByRole("button",{name:"Подтвердить передачу"});expect(button).toBeDisabled();
  fireEvent.click(screen.getByRole("checkbox",{name:"Подтверждаю переход"}));fireEvent.click(button);
  expect(save).toHaveBeenCalledTimes(1);expect(save).toHaveBeenCalledWith("next",true,["u","v"],null);
 });
 it("shows the responsible name and hides override without scoped permission",async()=>{
  mock.mockResolvedValue(page as never);const save=vi.fn();
  setup(<StageResponsibility accessRevision="17" userId="viewer" requestId="q" revision={revision} current={[{id:"u",name:"Assigned employee",needs_review:true}]} required={true} canOverride={false} disabled={false} canAssign onSave={save}/>);
  expect(screen.getByText("Assigned employee")).toBeInTheDocument();
  expect(screen.getByText("Проверьте назначение: сотрудник недоступен в текущем контексте.")).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Изменить ответственных"}));
  await screen.findByRole("group",{name:"Ответственные сотрудники"});
  expect(screen.queryByRole("checkbox",{name:/Запросить превышение/})).not.toBeInTheDocument();
 });
 it("clears the next employee when selecting a terminal stage",async()=>{
  mock.mockResolvedValue(page as never);const save=vi.fn();
  const value:RequestDetail={id:"q",number:"1",title:"Fixture",process_id:"p",process_name:"P",stage_id:"s",stage_name:"S",access_revision:"17",revision,terminal:false,description:"",priority:"normal",version_id:"v",can_edit_description:false,can_assign_responsible:true,can_override_wip:false,stage_responsibles:[],stage_responsible_ids:[],transitions:[{to_stage_id:"next",name:"Review",can_handoff:true,can_assign_responsible:true,terminal:false,require_confirmation:false,blocked_reason:null},{to_stage_id:"done",name:"Done",can_handoff:true,terminal:true,require_confirmation:false,blocked_reason:null}]};
  setup(<RequestHandoff userId="viewer" value={value} disabled={false} onHandoff={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Передать на следующий этап"}));
  fireEvent.change(screen.getByLabelText("Целевой этап"),{target:{value:"next"}});
  fireEvent.click(await screen.findByRole("checkbox",{name:"Assigned employee"}));
  fireEvent.change(screen.getByLabelText("Целевой этап"),{target:{value:"done"}});
  expect(screen.queryByRole("group",{name:"Ответственные на следующем этапе"})).not.toBeInTheDocument();
  expect(screen.queryByRole("checkbox",{name:/Запросить превышение/})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Подтвердить передачу"}));
  expect(save).toHaveBeenCalledWith("done",false,[],null);
 });
 it("retains selected employees across pages and blocks removal of the last required responsible",async()=>{
  mock.mockImplementation(async(_op,data)=>data?.["offset"]===50?{...page,items:[{id:"v",name:"Second employee",assigned:true,can_be_responsible:true}],next_offset:null} as never:{...page,items:[{id:"u",name:"Assigned employee",assigned:true,can_be_responsible:true}],next_offset:50} as never);
  const save=vi.fn();
  setup(<StageResponsibility accessRevision="17" userId="viewer" requestId="q" revision={revision} current={[{id:"u",name:"Assigned employee",needs_review:false}]} required disabled={false} canAssign onSave={save}/>);
  fireEvent.click(screen.getByRole("button",{name:"Изменить ответственных"}));
  const first=await screen.findByRole("checkbox",{name:"Assigned employee"});
  fireEvent.click(first);
  expect(screen.getByRole("button",{name:"Сохранить ответственных"})).toBeDisabled();
  fireEvent.click(first);
  fireEvent.click(screen.getByRole("button",{name:"Следующие участники"}));
  fireEvent.click(await screen.findByRole("checkbox",{name:"Second employee"}));
  fireEvent.click(screen.getByRole("button",{name:"Сохранить ответственных"}));
  expect(save).toHaveBeenCalledWith(["u","v"],null);
 });
 it("does not fetch audit for a viewer lacking the audit capability",()=>{
  setup(<RequestActivity userId="viewer" requestId="q" revision={revision} disabled={false} canViewWipAudit={false} onParticipant={vi.fn()}/>);
  expect(screen.queryByRole("button",{name:"Превышения WIP"})).not.toBeInTheDocument();
  expect(mock).not.toHaveBeenCalled();
 });
 it("paginates request-local audit including creation revision zero",async()=>{
  mock.mockImplementation(async(_op,data)=>data?.["before"]==="1"?{items:[{revision:"0",actor_name:"Manager",reason:"Initial intake",created_at:"2026-12-07T10:00:00Z",action:"request.created"}],next_before:null} as never:{items:[{revision:"1",actor_name:"Manager",reason:"Urgent work",created_at:"2026-12-07T10:00:00Z",action:"request.transitioned"}],next_before:"1"} as never);
  setup(<RequestWipAudit userId="viewer" requestId="q" revision={revision}/>);
  expect(await screen.findByText("Urgent work",{exact:false})).toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Далее"}));
  expect(await screen.findByText("Initial intake",{exact:false})).toBeInTheDocument();
  expect(mock).toHaveBeenLastCalledWith("crm_request_wip_audit",{request_id:"q",limit:50,before:"1"});
  expect(screen.getByRole("button",{name:"Далее"})).toBeDisabled();
 });
 it("shows informational visible count and preserves revision on warning save",async()=>{
  const refresh=vi.fn(async()=>{});mock.mockResolvedValue({column_id:"c",warning_limit:5,configuration_revision:"2"} as never);
  setup(<><BoardWipStatus warning={{column_id:"c",warning_limit:2,visible_active_count:"3",warning:true}}/><BoardWipSettings boardId="b" columns={[{id:"c",name:"Work"}]} items={[{column_id:"c",warning_limit:2,visible_active_count:"3",warning:true}]} revision={revision} disabled={false} onRefresh={refresh}/></>);
  expect(screen.getByText("Доступные активные заявки: 3 / 2")).toBeInTheDocument();
  expect(screen.getByText(/Переход не блокируется/)).toBeInTheDocument();
  fireEvent.click(screen.getByText("Информационные WIP-лимиты"));
  fireEvent.change(screen.getByLabelText("Колонка"),{target:{value:"c"}});
  fireEvent.change(screen.getByLabelText("Лимит предупреждения"),{target:{value:"5"}});
  fireEvent.click(screen.getByRole("button",{name:"Сохранить лимит"}));
  await waitFor(()=>expect(refresh).toHaveBeenCalledTimes(1));
  expect(mock).toHaveBeenCalledWith("crm_board_wip_warning_set",{board_id:"b",column_id:"c",configuration_revision:revision,warning_limit:5});
 });
 it("creates inactive rule and excludes terminal stages",async()=>{
  mock.mockImplementation(async op=>op==="crm_wip_rules"?{items:[],next_offset:null,configuration_revision:revision} as never:{configuration_revision:revision,departments:[],teams:[],employees:[],roles:[],memberships:[]} as never);
  const save=vi.fn();
  setup(<WorkflowWipSettings userId="owner" processId="p" revision={revision} stages={[{id:"s",name:"Work",is_initial:true,is_terminal:false},{id:"e",name:"Done",is_initial:false,is_terminal:true}]} disabled={false} onSave={save} onReload={()=>{}}/>);
  fireEvent.click(screen.getByRole("button",{name:"Настроить WIP"}));fireEvent.change(await screen.findByLabelText("Правило"),{target:{value:"new"}});
  fireEvent.change(screen.getByLabelText("Название правила"),{target:{value:"Capacity"}});
  fireEvent.change(screen.getByLabelText("Максимум активных заявок"),{target:{value:"3"}});
  expect(screen.queryByRole("checkbox",{name:"Done"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("checkbox",{name:"Work"}));
  expect(screen.getByRole("checkbox",{name:"Активное жёсткое ограничение"})).not.toBeChecked();
  fireEvent.click(screen.getByRole("button",{name:"Сохранить правило WIP"}));
  expect(save).toHaveBeenCalledWith({rule_id:null,process_id:"p",name:"Capacity",capacity:3,active:false,stage_ids:["s"],configuration_revision:revision,scope:"global",department_id:null,team_id:null});
 });
 it("allows only unchanged deactivation for an unavailable employee target",async()=>{
  const existing={id:"rule",process_id:"p",name:"Capacity",scope:"employee",employee_id:"u",department_id:null,team_id:null,capacity:3,active:true,stage_ids:["s"]};
  mock.mockImplementation(async op=>op==="crm_wip_rules"?{items:[existing],next_offset:null,configuration_revision:revision} as never:{configuration_revision:revision,departments:[],teams:[],employees:[{id:"u",name:"Employee",active:false,protected:false,role:"worker",locked:false}],roles:[{slug:"worker",name:"Worker",active:true}],memberships:[]} as never);
  const save=vi.fn();
  setup(<WorkflowWipSettings userId="owner" processId="p" revision={revision} stages={[{id:"s",name:"Work",is_initial:true,is_terminal:false}]} disabled={false} onSave={save} onReload={()=>{}}/>);
  fireEvent.click(screen.getByRole("button",{name:"Настроить WIP"}));fireEvent.change(await screen.findByLabelText("Правило"),{target:{value:"rule"}});
  const button=screen.getByRole("button",{name:"Сохранить правило WIP"});
  expect(button).toBeDisabled();
  fireEvent.click(screen.getByRole("checkbox",{name:"Активное жёсткое ограничение"}));
  expect(button).toBeEnabled();
  fireEvent.change(screen.getByLabelText("Максимум активных заявок"),{target:{value:"4"}});
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Максимум активных заявок"),{target:{value:"3"}});
  fireEvent.click(button);
  expect(save).toHaveBeenCalledExactlyOnceWith({rule_id:"rule",process_id:"p",name:"Capacity",capacity:3,active:false,stage_ids:["s"],configuration_revision:revision,scope:"employee",employee_id:"u"});
 });

});
