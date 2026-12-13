import {createFileRoute} from "@tanstack/react-router";
import {OrganizationWorkspace} from "@/components/admin/organization-workspace";
import {DelegatedEmployees} from "@/components/admin/delegated-employees";
import {useMe} from "@/hooks/use-auth";
import {isSystemOwner,hasPermission} from "@/lib/permissions";
import {EMPLOYEE_NAME_EDIT} from "@/lib/api/admin-delegation";
export const Route=createFileRoute("/_app/employees")({component:EmployeesPage});
function EmployeesPage(){
 const me=useMe();
 if(isSystemOwner(me))return <OrganizationWorkspace section="employees"/>;
 if(hasPermission(me,EMPLOYEE_NAME_EDIT))return <DelegatedEmployees key={me.id} userId={me.id}/>;
 return <p>Недостаточно прав для управления сотрудниками.</p>;
}
