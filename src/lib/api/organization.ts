import { gateway } from "../local-client";
export type UnitKind="department"|"team";
export type Department={id:string;name:string;active:boolean};
export type Team=Department&{department_id:string};
export type Membership={kind:UnitKind;unit_id:string;user_id:string;active:boolean};
export type Employee={id:string;name:string;login?:string;created_at?:string;role:string;active:boolean;protected:boolean;locked:boolean};
export type OrgRole={slug:string;name:string;active:boolean};
export type OrgSnapshot={
  configuration_revision:string;departments:Department[];teams:Team[];memberships:Membership[];
  employees:Employee[];roles:OrgRole[];
};
export const getOrganization=()=>gateway<OrgSnapshot>("crm_org_get",{});
export const saveUnit=(input:{configuration_revision:string;kind:UnitKind;unit_id:string|null;department_id:string|null;name:string})=>
  gateway<{id:string;configuration_revision:string}>("crm_org_unit_save",input);
export const setMembership=(input:{configuration_revision:string;kind:UnitKind;unit_id:string;user_id:string;active:boolean})=>
  gateway<{configuration_revision:string}>("crm_org_membership_set",input);
export const assignEmployeeRole=(user_id:string,role:string|null,configuration_revision:string)=>
  gateway<{configuration_revision:string}>("crm_employee_role_set",{user_id,role,configuration_revision});
export function membershipActive(snapshot:OrgSnapshot,kind:UnitKind,unitId:string,userId:string):boolean {
  return snapshot.memberships.some(m=>m.kind===kind&&m.unit_id===unitId&&m.user_id===userId&&m.active);
}

// Approved for the coordinated Board-first Preview source only.
// Deployment remains separate; no environment toggle or historical release approval.
export const employeeOnboardingEnabled:boolean=true;
export async function createEmployeeAccount(login:string,name:string,password:string,configuration_revision:string){
 if(!employeeOnboardingEnabled)throw new Error("Создание сотрудников не включено в текущий релиз.");
 return gateway<{id:string;configuration_revision:string}>("crm_employee_create",{login,name,password,configuration_revision});
}
export async function setEmployeeActive(user_id:string,active:boolean,configuration_revision:string){
 if(!employeeOnboardingEnabled)throw new Error("Активация сотрудников не включена в текущий релиз.");
 return gateway<{configuration_revision:string;changed:boolean}>("crm_employee_active_set",{user_id,active,configuration_revision});
}

export type EmployeeProfileValues={login:string;name:string;telegram:string;telegram_id:string|null;scroll_mode:"columns"|"page"};
export type EmployeeProfileMirror=Pick<EmployeeProfileValues,"name"|"telegram"|"telegram_id">;
export type EmployeeProfileSnapshot={id:string;protected:boolean;configuration_revision:string;values:EmployeeProfileValues;profile_mirror:EmployeeProfileMirror;synchronized:boolean};
export const getEmployeeProfile=(user_id:string)=>gateway<EmployeeProfileSnapshot>("crm_employee_profile_get",{user_id});
export const saveEmployeeProfile=(user_id:string,configuration_revision:string,expected:Pick<EmployeeProfileSnapshot,"values"|"profile_mirror">,values:EmployeeProfileValues)=>
 gateway<{configuration_revision:string;changed:boolean}>("crm_employee_profile_set",{user_id,configuration_revision,expected,...values});

export type EmployeeSecurityState={active:boolean;failed_logins:number;locked_until:string|null;permanently_locked:boolean;lock_started_at:string|null;password_changed_at:string};
export type EmployeeSecuritySnapshot={configuration_revision:string;state:EmployeeSecurityState;is_locked:boolean};
export const getEmployeeSecurity=(user_id:string)=>gateway<EmployeeSecuritySnapshot>("crm_employee_security_get",{user_id});
export const setEmployeeSecurity=(user_id:string,configuration_revision:string,expected:EmployeeSecurityState,action:"lock"|"unlock")=>
 gateway<{configuration_revision:string;changed:boolean}>("crm_employee_security_set",{user_id,configuration_revision,expected,action});

export const resetEmployeePasswordSecure=(user_id:string,configuration_revision:string,expected:EmployeeSecurityState,new_password:string)=>
 gateway<{configuration_revision:string;changed:boolean}>("crm_employee_password_reset",{user_id,configuration_revision,expected,new_password});
