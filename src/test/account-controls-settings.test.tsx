// @vitest-environment jsdom
import type {ReactNode} from "react";
import {QueryClient,QueryClientProvider} from "@tanstack/react-query";
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {cleanup,fireEvent,render,screen,waitFor,within} from "@testing-library/react";
import {AccountControls} from "@/components/layout/account-controls";

const mocks=vi.hoisted(()=>({
 profile:{
  id:"account-1",role:"creator",full_name:"Никита Алексеев",
  login:"nikita",telegram:"@nikita",telegram_id:"123456789",
  active:true,permissions:["profile.edit_self","profile.change_password"],
 },
 updateProfile:vi.fn(),
 changePassword:vi.fn(),
 updateScroll:vi.fn(),
 refetchProfile:vi.fn(),
 signOut:vi.fn(),
 toastSuccess:vi.fn(),
 toastError:vi.fn(),
}));

vi.mock("@/hooks/use-auth",()=>({
 useMe:()=>mocks.profile,
 useAuth:()=>({
  user:{id:"account-1",login:"nikita"},signOut:mocks.signOut,
  refetchProfile:mocks.refetchProfile,
 }),
}));
vi.mock("@/hooks/use-theme",()=>({
 useTheme:()=>({
  theme:"dark",preference:"dark",
  setPreference:vi.fn(),toggle:vi.fn(),
 }),
}));
vi.mock("@/lib/local-client",()=>({
 gateway:async()=>[{slug:"creator",name:"Креатор"}],
}));
vi.mock("@/lib/api",()=>({
 qk:{profile:(id:string)=>["profile",id],profiles:["profiles"]},
 updateOwnProfile:mocks.updateProfile,
 changeOwnPassword:mocks.changePassword,
 updateOwnKanbanScrollMode:mocks.updateScroll,
}));
vi.mock("@/lib/toast",()=>({
 toast:{success:mocks.toastSuccess,error:mocks.toastError,warning:vi.fn()},
}));
vi.mock("@/components/common",()=>({
 Avatar:()=> <div aria-hidden="true"/>,
}));
vi.mock("@/components/layout/kanban-scroll-settings",()=>({
 KanbanScrollSettings:()=> <div>Прокрутка Kanban-доски</div>,
}));
// Keep these tests about the account settings layout and commands, rather than
// Radix pointer/portal mechanics (exercised by the shared primitives elsewhere).
vi.mock("@/components/ui/dropdown-menu",()=>({
 DropdownMenu:({children}:{children:ReactNode})=><div>{children}</div>,
 DropdownMenuTrigger:({children}:{children:ReactNode})=><>{children}</>,
 DropdownMenuContent:({children}:{children:ReactNode})=><div role="menu">{children}</div>,
 DropdownMenuLabel:({children}:{children:ReactNode})=><div>{children}</div>,
 DropdownMenuSeparator:()=> <hr/>,
 DropdownMenuItem:({children,onSelect}:{children:ReactNode;onSelect?:()=>void})=>
  <button type="button" role="menuitem" onClick={onSelect}>{children}</button>,
}));
vi.mock("@/components/ui/dialog",()=>({
 Dialog:({open,children}:{open:boolean;children:ReactNode})=>open?<div>{children}</div>:null,
 DialogContent:({children}:{children:ReactNode})=><section role="dialog" aria-label="Настройки">{children}</section>,
 DialogHeader:({children}:{children:ReactNode})=><header>{children}</header>,
 DialogTitle:({children}:{children:ReactNode})=><h2>{children}</h2>,
 DialogDescription:({children}:{children:ReactNode})=><p>{children}</p>,
 DialogFooter:({children}:{children:ReactNode})=><footer>{children}</footer>,
}));

function renderAccount(){
 const qc=new QueryClient({defaultOptions:{queries:{retry:false}}});
 render(<QueryClientProvider client={qc}><AccountControls/></QueryClientProvider>);
 return qc;
}
function openSettings(){
 fireEvent.click(screen.getByRole("menuitem",{name:"Настройки"}));
 return screen.getByRole("dialog",{name:"Настройки"});
}

beforeEach(()=>{
 mocks.profile.permissions=["profile.edit_self","profile.change_password"];
 mocks.profile.full_name="Никита Алексеев";
 mocks.profile.telegram="@nikita";
 mocks.updateProfile.mockReset().mockResolvedValue({});
 mocks.changePassword.mockReset().mockResolvedValue({});
 mocks.updateScroll.mockReset().mockResolvedValue({mode:"columns"});
 mocks.signOut.mockReset().mockResolvedValue(undefined);
 mocks.refetchProfile.mockReset();
 mocks.toastSuccess.mockClear();
 mocks.toastError.mockClear();
});
afterEach(cleanup);

describe("Unified profile settings",()=>{
 it("shows only Settings and Logout in the profile menu",()=>{
  renderAccount();
  expect(within(screen.getByRole("menu")).getAllByRole("menuitem").map(item=>item.textContent?.trim()))
   .toEqual(["Настройки","Выйти из аккаунта"]);
  expect(screen.queryByRole("menuitem",{name:/Сменить пароль|Сменить данные/})).not.toBeInTheDocument();
 });
 it("displays a visually disabled immutable login and editable FIO and Telegram handle",()=>{
  renderAccount();
  const dialog=openSettings();
  const login=within(dialog).getByRole("textbox",{name:"Логин"});
  expect(login).toHaveValue("nikita");
  expect(login).toBeDisabled();
  expect(login).toHaveAttribute("readonly");
  expect(login).toHaveClass("cursor-not-allowed","bg-muted/70");
  expect(within(dialog).getByRole("textbox",{name:"ФИО"})).toHaveValue("Никита Алексеев");
  expect(within(dialog).getByRole("textbox",{name:"ФИО"})).toBeEnabled();
  expect(within(dialog).getByRole("textbox",{name:"Телеграмм"})).toHaveValue("@nikita");
  expect(within(dialog).getByRole("textbox",{name:"Телеграмм"})).toBeEnabled();
  expect(within(dialog).queryByText(/Telegram Id/)).not.toBeInTheDocument();
  expect(within(dialog).getByText("Прокрутка Kanban-доски")).toBeInTheDocument();
  expect(within(dialog).getByRole("button",{name:"Светлая"})).toBeInTheDocument();
  expect(within(dialog).getByRole("button",{name:"Тёмная"})).toBeInTheDocument();
  expect(within(dialog).queryByRole("button",{name:"Системная"})).not.toBeInTheDocument();
 });
 it("updates only name and Telegram handle, preserving immutable login and stored numeric ID",async()=>{
  renderAccount();
  const dialog=openSettings();
  fireEvent.change(within(dialog).getByRole("textbox",{name:"ФИО"}),{target:{value:"Никита Новый"}});
  fireEvent.change(within(dialog).getByRole("textbox",{name:"Телеграмм"}),{target:{value:"@newtag"}});
  fireEvent.click(within(dialog).getByRole("button",{name:"Сохранить изменения"}));
  await waitFor(()=>expect(mocks.updateProfile).toHaveBeenCalledExactlyOnceWith({
   full_name:"Никита Новый",telegram:"@newtag",
  }));
  await waitFor(()=>expect(mocks.toastSuccess).toHaveBeenCalledWith("Личные данные сохранены"));
  expect(screen.getByRole("dialog",{name:"Настройки"})).toBeInTheDocument();
 });
 it("protects both privileged sections separately while still permitting settings access",()=>{
  mocks.profile.permissions=[];
  renderAccount();
  const dialog=openSettings();
  expect(within(dialog).getByRole("textbox",{name:"ФИО"})).toBeDisabled();
  expect(within(dialog).getByRole("textbox",{name:"Телеграмм"})).toBeDisabled();
  expect(within(dialog).queryByRole("button",{name:"Сохранить изменения"})).not.toBeInTheDocument();
  expect(within(dialog).queryByText("Безопасность")).not.toBeInTheDocument();
  expect(within(dialog).queryByRole("button",{name:"Сменить пароль"})).not.toBeInTheDocument();
  expect(within(dialog).getByText("Редактирование личных данных недоступно для вашей роли.")).toBeInTheDocument();
 });
 it("hides password settings for an editor without password permission",()=>{
  mocks.profile.permissions=["profile.edit_self"];
  renderAccount();
  const dialog=openSettings();
  expect(within(dialog).getByRole("textbox",{name:"ФИО"})).toBeEnabled();
  expect(within(dialog).queryByText("Безопасность")).not.toBeInTheDocument();
  expect(within(dialog).queryByRole("button",{name:"Сменить пароль"})).not.toBeInTheDocument();
  expect(within(dialog).getByText("Интерфейс")).toBeInTheDocument();
 });
 it("changes password inside the settings dialog and clears the sensitive fields",async()=>{
  renderAccount();
  const dialog=openSettings();
  fireEvent.click(within(dialog).getByRole("button",{name:"Сменить пароль"}));
  fireEvent.change(within(dialog).getByLabelText("Текущий пароль"),{target:{value:"old-password-123"}});
  fireEvent.change(within(dialog).getByLabelText("Новый пароль"),{target:{value:"new-password-123"}});
  fireEvent.change(within(dialog).getByLabelText("Повторите новый пароль"),{target:{value:"new-password-123"}});
  fireEvent.click(within(dialog).getByRole("button",{name:"Обновить пароль"}));
  await waitFor(()=>expect(mocks.changePassword).toHaveBeenCalledExactlyOnceWith(
   "old-password-123","new-password-123"
  ));
  await waitFor(()=>expect(within(dialog).queryByLabelText("Текущий пароль")).not.toBeInTheDocument());
  expect(screen.getByRole("dialog",{name:"Настройки"})).toBeInTheDocument();
 });
 it("keeps logout in the profile menu",async()=>{
  renderAccount();
  fireEvent.click(screen.getByRole("menuitem",{name:"Выйти из аккаунта"}));
  await waitFor(()=>expect(mocks.signOut).toHaveBeenCalledTimes(1));
 });
});
