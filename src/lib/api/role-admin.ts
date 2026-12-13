import { gateway } from "../local-client";
export type AccessScope = "created" | "assigned" | "team" | "department" | "process" | "all";
export const SCOPE_LABELS: Record<AccessScope,string> = {
  created:"Созданные", assigned:"Назначенные", team:"Команда",
  department:"Подразделение", process:"Выбранные процессы", all:"Все заявки",
};
export function operationScopeLabel(key:string,scope:AccessScope):string{return scope==="all"&&["analytics.publish_reports","analytics.publish_dashboards"].includes(key)?"Право публикации":SCOPE_LABELS[scope];}
export type Grant = { key:string; scopes:AccessScope[]; processes:string[] };
export type AdminRole = {slug:string; name:string; active:boolean; grants:Grant[]};
export type AdminOperation = {key:string; label:string; group:string; scopes:AccessScope[]};
/** Presentation boundary during the migration. Does not grant or revoke permissions. */
export type PermissionDomain="global"|"request"|"other";
export function permissionDomain(key:string):PermissionDomain{
 if(["catalog.view","catalog.create","catalog.edit","catalog.delete","storage.view","storage.manage",
 "analytics.canonical_view","analytics.publish_reports","analytics.publish_dashboards",
 "staff.view","employees.manage","security.unlock_accounts","profile.edit_self","profile.change_password"].includes(key))return "global";
 if(["tasks.create","tasks.view_details","tasks.edit_description","tasks.assign","requests.edit_fields",
 "requests.transition","requests.approve_transition","history.view","requests.wip_audit_view","requests.wip_override"].includes(key))return "request";
 return "other";
}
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

/** Role-level configuration preview, not effective access to an individual request. */
export function configuredGrant(role:AdminRole,key:string):Grant{
 return role.grants.find(g=>g.key===key)??{key,scopes:[],processes:[]};
}
export function roleOperationGroups(snapshot:RoleAdminSnapshot,role:AdminRole,search:string,filter:"all"|"granted"|"denied"){
 const groups=new Map<string,AdminOperation[]>();
 const term=search.trim().toLocaleLowerCase("ru-RU");
 for(const op of snapshot.operations){
  const granted=configuredGrant(role,op.key).scopes.length>0;
  if((filter==="granted"&&!granted)||(filter==="denied"&&granted))continue;
  if(term&&!(op.label+" "+op.key+" "+op.group).toLocaleLowerCase("ru-RU").includes(term))continue;
  const items=groups.get(op.group)??[];items.push(op);groups.set(op.group,items);
 }
 return [...groups].map(([group,operations])=>({group,operations}));
}
export function configuredGrantSummary(grant:Grant,processes:AdminProcess[]):string{
 if(!grant.scopes.length)return "Не выдано";
 const labels=grant.scopes.map(scope=>scope==="process"?"Процессы: "+grant.processes.map(id=>processes.find(p=>p.id===id)?.name??"Недоступный процесс").join(", "):operationScopeLabel(grant.key,scope));
 return labels.join(" · ");
}
export function roleConfigurationWarnings(role:AdminRole,snapshot:RoleAdminSnapshot):string[]{
 const warnings:string[]=[];
 if(!role.active)warnings.push("Роль отключена. Настроенные разрешения не означают действующий доступ.");
 for(const op of snapshot.operations){
  const grant=configuredGrant(role,op.key);
  if(grant.scopes.includes("all")&&grant.scopes.length>1)warnings.push(op.label+": область «Все заявки» не ограничивается остальными выбранными областями.");
  const problem=grantProblem(grant,op,snapshot.processes);
  if(problem)warnings.push(op.label+": "+problem);
 }
 if(snapshot.operations.some(op=>op.key==="tasks.view_details")&&!configuredGrant(role,"tasks.view_details").scopes.length&&role.grants.some(g=>["tasks.edit_description","tasks.assign","requests.transition","requests.edit_fields","requests.approve_transition","history.view","requests.wip_audit_view"].includes(g.key)&&g.scopes.length))
  warnings.push("Выданы операции над заявками без разрешения просмотра карточки. Проверьте совместимость областей доступа.");
 return warnings;
}
