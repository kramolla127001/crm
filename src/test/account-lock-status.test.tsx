// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {AccountLockStatus, type AccountSecurityStatus} from "@/components/admin/account-lock-status";

afterEach(cleanup);
const base:AccountSecurityStatus={
 user_id:"employee-1",failed_logins:0,locked_until:null,
 permanently_locked:false,is_locked:false,
};
describe("Employee access status in administration",()=>{
 it("hides the security badge when an account is not blocked, even after failed logins",()=>{
  const view=render(<AccountLockStatus status={{...base,failed_logins:2}}
   canUnlock={false} onUnlock={vi.fn()}/>);
  expect(view.container).toBeEmptyDOMElement();
  view.rerender(<AccountLockStatus status={{...base,failed_logins:4}}
   canUnlock={false} onUnlock={vi.fn()}/>);
  expect(view.container).toBeEmptyDOMElement();
  view.rerender(<AccountLockStatus status={undefined}
   canUnlock={false} onUnlock={vi.fn()}/>);
  expect(view.container).toBeEmptyDOMElement();
 });
 it("shows the end of a temporary lock and support instructions to managers",()=>{
  render(<AccountLockStatus
   status={{...base,failed_logins:4,is_locked:true,locked_until:"2026-11-24T18:00:00Z"}}
   canUnlock={false} onUnlock={vi.fn()}/>);
  expect(screen.getByRole("status")).toHaveTextContent("Вход заблокирован до");
  expect(screen.getByText(/через суперпользователя или технического специалиста/)).toBeInTheDocument();
 });
 it("instructs the superuser to enable Active instead of showing a separate unlock button",()=>{
  render(<AccountLockStatus
   status={{...base,failed_logins:4,is_locked:true,locked_until:"2026-11-25T12:00:00Z"}}
   canUnlock={false} canActivate onUnlock={vi.fn()}/>);
  expect(screen.getByText(/включите флажок «Активен»/)).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Разблокировать учётную запись"})).not.toBeInTheDocument();
 });
 it("offers a working unlock control only to technical specialists",()=>{
  const unlock=vi.fn();
  render(<AccountLockStatus
   status={{...base,failed_logins:6,is_locked:true,permanently_locked:true}}
   canUnlock onUnlock={unlock}/>);
  expect(screen.getByRole("status")).toHaveTextContent("Бессрочная блокировка");
  fireEvent.click(screen.getByRole("button",{name:"Разблокировать учётную запись"}));
  expect(unlock).toHaveBeenCalledOnce();
 });
 it("does not offer unlock before a ban or when a mutation is pending",()=>{
  const view=render(<AccountLockStatus status={base} canUnlock onUnlock={vi.fn()}/>);
  expect(view.container).toBeEmptyDOMElement();
  expect(screen.queryByRole("button",{name:"Разблокировать учётную запись"})).not.toBeInTheDocument();
  view.rerender(<AccountLockStatus
   status={{...base,is_locked:true,failed_logins:5}} canUnlock busy onUnlock={vi.fn()}/>);
  expect(screen.getByRole("button",{name:"Разблокировать учётную запись"})).toBeDisabled();
 });
});
