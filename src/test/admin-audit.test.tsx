// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen,waitFor} from "@testing-library/react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import type {ReactNode} from "react";
import {AdminAuditPage} from "@/routes/_app.admin-audit";
import {adminAuditLabel} from "@/lib/api/admin-audit";
import {gateway} from "@/lib/local-client";
const {me}=vi.hoisted(()=>({me:vi.fn()}));
vi.mock("@/hooks/use-auth",()=>({useMe:me}));
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
vi.mock("@tanstack/react-router",()=>({createFileRoute:()=> (options:unknown)=>options,Link:({to,children}:{to:string;children:ReactNode})=><a href={to}>{children}</a>}));
vi.mock("@/components/common",()=>({PageHeader:({title}:{title:string})=><h1>{title}</h1>,LoadingState:()=> <p>Загрузка</p>,ErrorState:()=> <p>Ошибка</p>}));
function mount(){const client=new QueryClient({defaultOptions:{queries:{retry:false}}});return render(<QueryClientProvider client={client}><AdminAuditPage/></QueryClientProvider>);}
afterEach(cleanup);
beforeEach(()=>{me.mockReset();vi.mocked(gateway).mockReset();});
describe("administrative audit",()=>{
 it("uses fixed metadata RPC and opaque decimal-string cursor, not a row offset",async()=>{
  me.mockReturnValue({id:"synthetic",role:"superuser",active:true,permissions:["*"]});
  vi.mocked(gateway).mockResolvedValueOnce({configuration_revision:"9007199254740994",items:[{revision:"9007199254740993",created_at:"2026-01-01T00:00:00Z",action:"role.rename",subject:"custom_fixture"}],next_before_revision:"9007199254740993"}).mockResolvedValueOnce({configuration_revision:"9007199254740994",items:[],next_before_revision:null});
  mount();
  expect(await screen.findByText("Переименование роли")).toBeInTheDocument();
  expect(gateway).toHaveBeenLastCalledWith("crm_admin_audit_list",{before_revision:null});
  fireEvent.click(screen.getByRole("button",{name:"Следующая страница"}));
  await waitFor(()=>expect(gateway).toHaveBeenLastCalledWith("crm_admin_audit_list",{before_revision:"9007199254740993"}));
  expect(await screen.findByText("Нет записей на этой странице.")).toBeInTheDocument();
  expect(screen.getByRole("button",{name:"Следующая страница"})).toBeDisabled();
 });
 it("does not fetch audit for a nonowner or inactive account",()=>{
  me.mockReturnValue({id:"synthetic",role:"operator",active:true});
  const v=mount();expect(screen.getByRole("status")).toHaveTextContent("системному владельцу");v.unmount();
  me.mockReturnValue({id:"synthetic",role:"superuser",active:false});
  mount();expect(screen.getByRole("status")).toHaveTextContent("системному владельцу");
  expect(gateway).not.toHaveBeenCalled();
 });
 it("does not render unknown action codes or prototype properties as labels",()=>{
  expect(adminAuditLabel("unrecognized.future.action")).toBe("Другое изменение конфигурации");
  expect(adminAuditLabel("toString")).toBe("Другое изменение конфигурации");
 });
});
