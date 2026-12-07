import { gateway } from "../local-client";
export type AccessScope = "created" | "assigned" | "team" | "department" | "process" | "all";
export const SCOPE_LABELS: Record<AccessScope,string> = {
  created:"Созданные", assigned:"Назначенные", team:"Команда",
  department:"Подразделение", process:"Выбранные процессы", all:"Все заявки",
};
export type Grant = { key:string; scopes:AccessScope[]; processes:string[] };
export type AdminRole = {slug:string; name:string; active:boolean; grants:Grant[]};
export type AdminOperation = {key:string; label:string; group:string; scopes:AccessScope[]};
export type AdminProcess = {id:string; name:string; active:boolean};
export type RoleAdminSnapshot = {
  configuration_revision:string; roles:AdminRole[]; operations:AdminOperation[]; processes:AdminProcess[];
};
export const getRoleAdmin = () => gateway<RoleAdminSnapshot>("crm_role_admin_get",{});
export const renameRole = (role:string,name:string,configuration_revision:string) =>
  gateway<{configuration_revision:string}>("crm_role_rename",{role,name,configuration_revision});
export const saveRoleGrant = (role:string,grant:Grant,configuration_revision:string) =>
  gateway<{configuration_revision:string}>("crm_role_grant_set",{role,...grant,configuration_revision});
export function toggleScope(grant:Grant,scope:AccessScope,enabled:boolean):Grant {
  const scopes = enabled ? [...new Set([...grant.scopes,scope])] : grant.scopes.filter(s=>s!==scope);
  return {...grant,scopes,processes:scopes.includes("process")?grant.processes:[]};
}
export function grantProblem(grant:Grant,op:AdminOperation,processes:AdminProcess[]):string|null {
  if(grant.key!==op.key || grant.scopes.some(s=>!op.scopes.includes(s)))return "Недопустимая область доступа.";
  if(grant.scopes.includes("process") && !grant.processes.length)return "Выберите хотя бы один бизнес-процесс.";
  if(!grant.scopes.includes("process") && grant.processes.length)return "Процессы требуют соответствующей области доступа.";
  if(grant.processes.some(id=>!processes.some(p=>p.id===id&&p.active)))return "Удалите недоступные процессы из выбора.";
  return null;
}
