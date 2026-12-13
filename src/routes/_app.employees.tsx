import {createFileRoute} from "@tanstack/react-router";
import {OrganizationWorkspace} from "@/components/admin/organization-workspace";
import {DelegatedEmployees} from "@/components/admin/delegated-employees";
import {useMe} from "@/hooks/use-auth";
import {EMPLOYEE_NAME_EDIT} from "@/lib/api/admin-delegation";
export const Route=createFileRoute("/_app/employees")({component:EmployeesPage});
function EmployeesPage(){
 const me=useMe();
 if(me.active&&me.role==="superuser"&&me.permissions?.includes("*"))return <OrganizationWorkspace section="employees"/>;
 if(me.active&&me.permissions?.includes(EMPLOYEE_NAME_EDIT))return <DelegatedEmployees key={me.id} userId={me.id}/>;
 return <p>Недостаточно прав для управления сотрудниками.</p>;
}
