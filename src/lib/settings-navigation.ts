import type { Profile } from "./types";
import { canManageEmployees,canAdministerCategories,canUnlockAccounts } from "./permissions";

type SettingsActor=Pick<Profile,"id"|"role"|"active"|"permissions">;
export type SettingsSectionId="processes"|"roles"|"organization"|"boards"|"audit"|"system"|"legacy-boards"|"legacy-administration";
export type SettingsSection={id:SettingsSectionId;to:"/processes"|"/roles"|"/organization"|"/canonical-boards"|"/admin-audit"|"/system-settings"|"/boards"|"/employees";title:string;description:string;group:"canonical"|"legacy"};
const canonical:readonly SettingsSection[]=[
 {id:"processes",to:"/processes",title:"Бизнес-процессы",description:"Этапы, переходы, формы, условия, ответственные и WIP.",group:"canonical"},
 {id:"roles",to:"/roles",title:"Роли и разрешения",description:"Пользовательские роли, операции и области доступа.",group:"canonical"},
 {id:"organization",to:"/organization",title:"Организационная структура",description:"Подразделения, команды, членство и назначение ролей.",group:"canonical"},
 {id:"boards",to:"/canonical-boards",title:"Доски и представления",description:"Настройки досок, состав колонок, доступ и представления. Настройки доступны при наличии серверного разрешения.",group:"canonical"},
 {id:"audit",to:"/admin-audit",title:"Журнал настроек",description:"История административных операций и ревизий конфигурации.",group:"canonical"},
 {id:"system",to:"/system-settings",title:"Системные настройки",description:"Название приложения, часовой пояс и видимость пунктов меню.",group:"canonical"},
];
const legacyBoards:SettingsSection={id:"legacy-boards",to:"/boards",title:"Прежние воронки",description:"Отдельный прежний механизм досок, не связанный с универсальными заявками.",group:"legacy"};
const legacyAdmin:SettingsSection={id:"legacy-administration",to:"/employees",title:"Прежнее администрирование",description:"Существующие настройки сотрудников, категорий и безопасности в пределах ранее выданных прав.",group:"legacy"};
/** Navigation projection only. Never substitutes for server authorization. */
export function settingsSections(me:SettingsActor|null|undefined):SettingsSection[]{
 if(!me?.active||me.role==="pending")return [];
 const owner=me.role==="superuser";
 const result:SettingsSection[]=owner?[...canonical,legacyBoards]:[];
 if(canManageEmployees(me)||canAdministerCategories(me)||canUnlockAccounts(me))result.push(legacyAdmin);
 return result;
}
export function settingsNavigationActive(pathname:string):boolean{
 return ["/settings","/system-settings","/admin-audit","/processes","/roles","/organization","/boards","/employees","/categories"].some(path=>pathname===path||pathname.startsWith(path+"/"));
}
