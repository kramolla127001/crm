// @vitest-environment jsdom
import {cleanup,fireEvent,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {SettingsEditor} from "@/routes/_app.system-settings";
import {DEFAULT_SYSTEM_SETTINGS,settingsDraft,systemSettingsProblem,formatSystemTime,saveSystemSettings,getSystemSettings,getAdminSystemSettings,type AdminSystemSettings} from "@/lib/api/system-settings";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
vi.mock("@tanstack/react-router",()=>({createFileRoute:()=> (options:unknown)=>options,Link:()=>null}));
vi.mock("@/hooks/use-auth",()=>({useMe:vi.fn()}));
vi.mock("@/components/common",()=>({PageHeader:()=>null,LoadingState:()=>null,ErrorState:()=>null}));
afterEach(cleanup);
const snapshot:AdminSystemSettings={...settingsDraft(DEFAULT_SYSTEM_SETTINGS),configuration_revision:"9007199254740993"};
describe("system presentation settings",()=>{
 it("validates names and IANA timezone and preserves nested defaults",()=>{
  const draft=settingsDraft(snapshot);draft.navigation.storage=false;
  expect(snapshot.navigation.storage).toBe(true);
  expect(systemSettingsProblem(draft)).toBeNull();
  expect(systemSettingsProblem({...draft,app_name:"  "})).not.toBeNull();
  expect(systemSettingsProblem({...draft,timezone:"Mars/Olympus"})).not.toBeNull();
  expect(systemSettingsProblem({...draft,timezone:"Europe/Amsterdam"})).toBeNull();
  expect(formatSystemTime("2026-01-15T12:00:00Z","Europe/Amsterdam")).toContain("13:00");
  expect(formatSystemTime("2026-07-15T12:00:00Z","Europe/Amsterdam")).toContain("14:00");
 });
 it("saves only presentation settings and a string revision",async()=>{
  await getSystemSettings();expect(gateway).toHaveBeenLastCalledWith("crm_system_settings_get",{});
  await getAdminSystemSettings();expect(gateway).toHaveBeenLastCalledWith("crm_system_settings_admin_get",{});
  await saveSystemSettings(settingsDraft(snapshot),snapshot.configuration_revision);
  expect(gateway).toHaveBeenLastCalledWith("crm_system_settings_save",{settings:settingsDraft(snapshot),configuration_revision:"9007199254740993"});
 });
 it("edits name and navigation, blocks invalid timezone, resets without mutating snapshot",()=>{
  const save=vi.fn();
  render(<SettingsEditor snapshot={snapshot} disabled={false} onSave={save}/>);
  expect(screen.queryByRole("checkbox",{name:"Прежняя аналитика"})).not.toBeInTheDocument();
  expect(screen.queryByRole("checkbox",{name:"Прежние заявки"})).not.toBeInTheDocument();
  const button=screen.getByRole("button",{name:"Сохранить настройки"});
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Название приложения"),{target:{value:"  Demo CRM  "}});
  fireEvent.click(screen.getByRole("checkbox",{name:"Хранилище"}));
  fireEvent.change(screen.getByLabelText("Часовой пояс (IANA)"),{target:{value:"Mars/Olympus"}});
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Часовой пояс (IANA)"),{target:{value:"Europe/Amsterdam"}});
  fireEvent.click(button);
  expect(save).toHaveBeenCalledWith({app_name:"Demo CRM",timezone:"Europe/Amsterdam",navigation:{...snapshot.navigation,storage:false}});
  expect(snapshot.navigation.storage).toBe(true);
  fireEvent.click(screen.getByRole("button",{name:"Сбросить изменения"}));
  expect(button).toBeDisabled();
 });
});
