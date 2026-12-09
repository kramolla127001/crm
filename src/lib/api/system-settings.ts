import {gateway} from "../local-client";
export const NAVIGATION_MODULES=["legacy_tasks","catalog","storage","analytics"] as const;
export type NavigationModule=typeof NAVIGATION_MODULES[number];
export type SystemSettings={app_name:string;timezone:string;navigation:Record<NavigationModule,boolean>};
export type AdminSystemSettings=SystemSettings&{configuration_revision:string};
export const DEFAULT_SYSTEM_SETTINGS:SystemSettings={app_name:"CRM",timezone:"UTC",navigation:{legacy_tasks:true,catalog:true,storage:true,analytics:true}};
export const getSystemSettings=()=>gateway<SystemSettings>("crm_system_settings_get",{});
export const getAdminSystemSettings=()=>gateway<AdminSystemSettings>("crm_system_settings_admin_get",{});
export const saveSystemSettings=(settings:SystemSettings,configuration_revision:string)=>gateway<AdminSystemSettings>("crm_system_settings_save",{settings,configuration_revision});
export function settingsDraft(snapshot:SystemSettings):SystemSettings{return {app_name:snapshot.app_name,timezone:snapshot.timezone,navigation:{...snapshot.navigation}};}
export function systemSettingsProblem(s:SystemSettings):string|null{
 const name=s.app_name.trim();
 if(!name||[...name].length>80||[...name].some(ch=>{const code=ch.charCodeAt(0);return code<32||(code>=127&&code<=159);}))return "Введите название от 1 до 80 символов без управляющих символов.";
 if(s.timezone.length>100||!(s.timezone==="UTC"||/^[A-Za-z_+-]+(\/[A-Za-z0-9_+-]+)+$/.test(s.timezone))||/^(posix|right)\//.test(s.timezone))return "Укажите часовой пояс IANA, например Europe/Moscow.";
 try{new Intl.DateTimeFormat("ru-RU",{timeZone:s.timezone});}catch{return "Неизвестный часовой пояс.";}
 return null;
}
export function formatSystemTime(value:string,timezone:string):string{
 const date=new Date(value);
 if(!Number.isFinite(date.getTime()))return "—";
 try{return new Intl.DateTimeFormat("ru-RU",{dateStyle:"short",timeStyle:"medium",timeZone:timezone}).format(date);}
 catch{return new Intl.DateTimeFormat("ru-RU",{dateStyle:"short",timeStyle:"medium",timeZone:"UTC"}).format(date);}
}
