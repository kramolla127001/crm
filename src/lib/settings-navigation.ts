import type { Profile } from "./types";
import {EMPLOYEE_NAME_EDIT} from "./api/admin-delegation";

type SettingsActor=Pick<Profile,"id"|"role"|"active"|"permissions">;
export type SettingsSectionId="roles"|"employees"|"organization"|"boards"|"audit"|"system";
export type SettingsSection={id:SettingsSectionId;to:"/roles"|"/employees"|"/organization"|"/canonical-boards"|"/admin-audit"|"/system-settings";title:string;description:string;group:"canonical"};
const canonical:readonly SettingsSection[]=[
 {id:"roles",to:"/roles",title:"Роли и разрешения",description:"Пользовательские роли, операции и области доступа.",group:"canonical"},
 {id:"employees",to:"/employees",title:"Сотрудники",description:"Учётные записи, роли, членство, безопасность и персональные разрешения.",group:"canonical"},
 {id:"organization",to:"/organization",title:"Организационная структура",description:"Подразделения и команды.",group:"canonical"},
 {id:"boards",to:"/canonical-boards",title:"Настройки досок",description:"Конструктор, публикация, колонки, персональный доступ, WIP и общие представления.",group:"canonical"},
 {id:"audit",to:"/admin-audit",title:"Журнал настроек",description:"История административных операций и ревизий конфигурации.",group:"canonical"},
 {id:"system",to:"/system-settings",title:"Системные настройки",description:"Название приложения, часовой пояс и видимость пунктов меню.",group:"canonical"},
];
/** Navigation projection only. Never substitutes for server authorization. */
export function settingsSections(me:SettingsActor|null|undefined):SettingsSection[]{
 if(!me?.active)return [];
 if(me.role==="superuser"&&me.permissions?.includes("*"))return [...canonical];
 if(me.permissions?.includes(EMPLOYEE_NAME_EDIT))return [{id:"employees",to:"/employees",title:"Сотрудники",description:"Редактирование ФИО в назначенной области.",group:"canonical"}];
 return [];
}
export function settingsNavigationActive(pathname:string):boolean{
 return ["/settings","/system-settings","/admin-audit","/processes","/roles","/employees","/organization","/canonical-boards"].some(path=>pathname===path||pathname.startsWith(path+"/"));
}
