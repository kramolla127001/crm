import {gateway} from "../local-client";
export const EMPLOYEE_NAME_EDIT="admin.employee_name.edit";
export type AdminScopeTarget={id:string;name:string;eligible:boolean;assigned:boolean;effective:boolean};
export type AdminScopeSnapshot={configuration_revision:string;delegate_eligible:boolean;capability_effective:boolean;targets:AdminScopeTarget[]};
export type ScopedEmployee={id:string;name:string;synchronized:boolean};
export const getAdminScope=(delegate_id:string)=>gateway<AdminScopeSnapshot>("crm_admin_scope_get",{delegate_id});
export const setAdminScope=(delegate_id:string,target_id:string,allowed:boolean,configuration_revision:string)=>
 gateway<{configuration_revision:string;changed:boolean}>("crm_admin_scope_set",{delegate_id,target_id,allowed,configuration_revision});
export const getScopedEmployees=()=>gateway<{configuration_revision:string;items:ScopedEmployee[]}>("crm_admin_employee_names");
export const setScopedEmployeeName=(target_id:string,expected_name:string,name:string,configuration_revision:string)=>
 gateway<{configuration_revision:string;changed:boolean}>("crm_admin_employee_name_set",{target_id,expected_name,name,configuration_revision});
