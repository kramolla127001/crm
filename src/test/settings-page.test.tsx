// @vitest-environment jsdom
import {cleanup,render,screen} from "@testing-library/react";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import type {ReactNode} from "react";
import {SettingsPage} from "@/routes/_app.settings";
const {me}=vi.hoisted(()=>({me:vi.fn()}));
vi.mock("@/hooks/use-auth",()=>({useMe:me}));
vi.mock("@tanstack/react-router",()=>({createFileRoute:()=> (options:unknown)=>options,Link:({to,children}:{to:string;children:ReactNode})=><a href={to}>{children}</a>}));
vi.mock("@/components/common",()=>({PageHeader:({title}:{title:string})=><h1>{title}</h1>}));
afterEach(cleanup);
beforeEach(()=>me.mockReset());
describe("central CRM settings workspace",()=>{
 it("shows only canonical owner settings",()=>{
  me.mockReturnValue({id:"synthetic",role:"superuser",active:true,permissions:["*"]});
  render(<SettingsPage/>);
  expect(screen.queryByRole("link",{name:/Бизнес-процессы/})).not.toBeInTheDocument();
  expect(screen.getByRole("link",{name:/Роли и разрешения/})).toHaveAttribute("href","/roles");
  expect(screen.getByRole("link",{name:/Сотрудники/})).toHaveAttribute("href","/employees");
  expect(screen.getByRole("link",{name:/Организационная структура/})).toHaveAttribute("href","/organization");
  expect(screen.getByRole("link",{name:/Настройки досок/})).toHaveAttribute("href","/canonical-boards");
  expect(screen.getByRole("link",{name:/Журнал настроек/})).toHaveAttribute("href","/admin-audit");
  expect(screen.getByRole("link",{name:/Системные настройки/})).toHaveAttribute("href","/system-settings");
  expect(screen.queryByRole("region",{name:"Прежние разделы"})).not.toBeInTheDocument();
  expect(screen.getAllByRole("link")).toHaveLength(6);
  expect(screen.queryByRole("link",{name:/Прежние воронки/})).not.toBeInTheDocument();
 });
 it("does not expose retired administration to a delegated legacy employee manager",()=>{
  me.mockReturnValue({id:"synthetic",role:"operator",active:true,permissions:["employees.manage"]});
  render(<SettingsPage/>);
  expect(screen.queryByRole("link")).not.toBeInTheDocument();
  expect(screen.getByRole("status")).toHaveTextContent("Недостаточно прав");
 });
 it("denies direct navigation when there is no settings entitlement",()=>{
  me.mockReturnValue({id:"synthetic",role:"operator",active:true,permissions:["tasks.create","categories.view"]});
  render(<SettingsPage/>);
  expect(screen.getByRole("status")).toHaveTextContent("Недостаточно прав");
  expect(screen.queryByRole("link")).not.toBeInTheDocument();
 });
});
