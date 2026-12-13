// @vitest-environment jsdom
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import type {ReactNode} from "react";
import {RolesPage} from "@/routes/_app.roles";
import {gateway} from "@/lib/local-client";
import type {RoleAdminSnapshot} from "@/lib/api/role-admin";
const {me}=vi.hoisted(()=>({me:vi.fn()}));
vi.mock("@/hooks/use-auth",()=>({useMe:me}));
vi.mock("@tanstack/react-router",()=>({createFileRoute:()=> (options:unknown)=>options,Link:({to,children}:{to:string;children:ReactNode})=><a href={to}>{children}</a>}));
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const mock=vi.mocked(gateway);
function setup(){
 let snapshot:RoleAdminSnapshot={configuration_revision:"9",roles:[{slug:"operator",name:"Оператор",active:true,grants:[]},{slug:"reviewer",name:"Проверяющий",active:true,grants:[]},{slug:"superuser",name:"Системная",active:true,grants:[]}],operations:[{key:"requests.transition",label:"Переход",group:"Заявки",scopes:["created","process","all"]}],processes:[{id:"p",name:"Поддержка",active:true}]};
 mock.mockImplementation(async(op,data)=>{
  if(op==="crm_role_admin_get")return snapshot as never;
  if(op==="crm_role_grant_set"){snapshot={...snapshot,configuration_revision:"10",roles:snapshot.roles.map(r=>r.slug==="operator"?{...r,grants:[{key:"requests.transition",scopes:["process"],processes:["p"]}]}:r)};return {configuration_revision:"10"} as never;}
  throw Error("Unexpected "+op+" "+JSON.stringify(data));
 });
 const client=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={client}><RolesPage/></QueryClientProvider>);
}
beforeEach(()=>{mock.mockReset();me.mockReturnValue({id:"owner",role:"superuser",active:true});});
afterEach(cleanup);
describe("canonical role cards and dialog",()=>{
 it("filters cards, hides protected roles, and opens an inline scoped grant editor",async()=>{
  setup();await screen.findByRole("button",{name:"Редактировать роль Оператор"});
  expect(screen.queryByRole("button",{name:"Редактировать роль Системная"})).not.toBeInTheDocument();
  fireEvent.change(screen.getByLabelText("Поиск по названию или коду роли"),{target:{value:"operator"}});
  expect(screen.queryByRole("button",{name:"Редактировать роль Проверяющий"})).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button",{name:"Редактировать роль Оператор"}));
  const dialog=await screen.findByRole("dialog",{name:"Редактирование роли: Оператор"});
  fireEvent.click(within(dialog).getByRole("button",{name:"Настроить: Переход"}));
  fireEvent.click(within(dialog).getByRole("checkbox",{name:"Выбранные процессы"}));
  expect(within(dialog).getByRole("button",{name:"Сохранить разрешение"})).toBeDisabled();
  fireEvent.click(within(dialog).getByRole("checkbox",{name:"Поддержка"}));
  fireEvent.click(within(dialog).getByRole("button",{name:"Сохранить разрешение"}));
  await waitFor(()=>expect(mock).toHaveBeenCalledWith("crm_role_grant_set",{role:"operator",key:"requests.transition",scopes:["process"],processes:["p"],configuration_revision:"9"}));
  await within(dialog).findByText("Разрешение сохранено.");
  expect(mock.mock.calls.some(([op])=>op==="manage_role")).toBe(false);
 });
 it("does not fetch role configuration for a non-owner",()=>{
  me.mockReturnValue({id:"operator",role:"operator",active:true});setup();
  expect(screen.getByText("Раздел доступен системному владельцу.")).toBeInTheDocument();
  expect(mock).not.toHaveBeenCalled();
 });
});
