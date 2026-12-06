import { createFileRoute, useNavigate } from "@tanstack/react-router";
import { useMemo, useState } from "react";
import { GripVertical } from "lucide-react";
import { useQuery,useQueryClient } from "@tanstack/react-query";
import { toast } from "@/lib/toast";
import { useProfiles } from "@/hooks/use-data";
import { useAuth, useMe } from "@/hooks/use-auth";
import { qk,manageEmployee,updateEmployeeAccount,manageRole,manageRoleCategory,createEmployee,resetEmployeePassword, type EmployeeAccountData } from "@/lib/api";
import { hasPermission,canManageEmployees,canManageCategories,canUnlockAccounts } from "@/lib/permissions";
import { CategoriesPanel } from "@/components/admin/categories-panel";
import { PasswordGeneratorField } from "@/components/admin/password-generator-field";
import { AccountLockStatus, type AccountSecurityStatus } from "@/components/admin/account-lock-status";
import { isValidTelegramId } from "@/lib/staff-account";
import { effectiveAccountActive } from "@/lib/account-access";
import { ROLE_LABELS } from "@/lib/labels";
import { gateway } from "@/lib/local-client";
import { groupRolesByCategory, reorderRoleCategories, sortRoleCategories } from "@/lib/role-groups";
import { PageHeader,LoadingState,ErrorState } from "@/components/common";
import { Button } from "@/components/ui/button";
import { EntityFormDialog } from "@/components/ui/entity-form-dialog";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { type Profile, type Role, type AppRole, type AppPermission, type AppRolePermission, type RoleCategory } from "@/lib/types";
import { WORKFLOW_COLUMNS, WORKFLOW_COLUMN_IDS, normalizeWorkflowColumns, type WorkflowColumnId } from "@/lib/workflow-columns";

type AdminTab = "staff" | "roles" | "categories";

export const Route=createFileRoute("/_app/employees")({
 validateSearch: (search: Record<string, unknown>): { tab?: AdminTab | undefined } => ({
  tab: search["tab"] === "staff" || search["tab"] === "roles" || search["tab"] === "categories"
   ? search["tab"] : undefined,
 }),
 component: AdministrationPage,
});

function AdministrationPage() {
 const me=useMe();
 const canStaff=canManageEmployees(me)||canUnlockAccounts(me);
 const canCategories=canManageCategories(me);
 const isRoot=me.role==="superuser";
 const search=Route.useSearch();
 const navigate=useNavigate({from:"/employees"});
 const defaultTab:AdminTab=canStaff ? "staff" : "categories";
 const tab:AdminTab=search.tab==="categories"&&canCategories ? "categories"
  : search.tab==="roles"&&isRoot ? "roles"
  : search.tab==="staff"&&canStaff ? "staff" : defaultTab;

 if(!canStaff&&!canCategories)return <div>Недостаточно прав для администрирования</div>;

 const changeTab=(next:AdminTab)=>void navigate({
  to:"/employees",
  search:{tab:next},
  replace:true,
 });

 return <div className={tab==="categories"
  ? "flex h-full min-h-0 min-w-0 flex-col gap-5"
  : "space-y-5"
 }>
  <PageHeader title="Администрирование"/>
  <nav aria-label="Разделы администрирования" className="flex shrink-0 flex-wrap gap-2 border-b pb-3">
   {canStaff&&<Button type="button" variant={tab==="staff"?"default":"ghost"} aria-current={tab==="staff"?"page":undefined} onClick={()=>changeTab("staff")}>Сотрудники</Button>}
   {isRoot&&<Button type="button" variant={tab==="roles"?"default":"ghost"} aria-current={tab==="roles"?"page":undefined} onClick={()=>changeTab("roles")}>Роли и разрешения</Button>}
   {canCategories&&<Button type="button" variant={tab==="categories"?"default":"ghost"} aria-current={tab==="categories"?"page":undefined} onClick={()=>changeTab("categories")}>Категории</Button>}
  </nav>
  {tab==="categories" ? <div className="min-h-0 min-w-0 flex-1"><CategoriesPanel/></div> : <EmployeesManagement tab={tab}/>}
 </div>;
}
type Draft={slug:string;name:string;description:string;active:boolean;permissions:string[];workflowColumns:WorkflowColumnId[];categoryId:string|null;isNew:boolean};
const ROLES_KEY=["rbac","roles"] as const;
const PERMS_KEY=["rbac","permissions"] as const;
const ASSIGN_KEY=["rbac","assignments"] as const;
const ROLE_CATEGORIES_KEY=["rbac","role-categories"] as const;

function EmployeesManagement({tab}:{tab:"staff"|"roles"}){
 const me=useMe(),profiles=useProfiles(),qc=useQueryClient();
 const {refetchProfile}=useAuth();
 const isRoot=me.role==="superuser",isManager=canManageEmployees(me),isTechnician=me.role==="technical_specialist"&&canUnlockAccounts(me);
 const [changes,setChanges]=useState<Record<string,{role:Role}>>({});
 const [busy,setBusy]=useState<string|null>(null);
 const [draft,setDraft]=useState<Draft|null>(null);
 const [roleSearch,setRoleSearch]=useState("");
 const [roleCategoryManagerOpen,setRoleCategoryManagerOpen]=useState(false);
 const [newRoleCategory,setNewRoleCategory]=useState("");
 const [editingRoleCategory,setEditingRoleCategory]=useState<string|null>(null);
 const [editingCategoryName,setEditingCategoryName]=useState("");
 const [categoryBusy,setCategoryBusy]=useState(false);
 const [draggedCategoryId,setDraggedCategoryId]=useState<string|null>(null);
 const [dropCategoryId,setDropCategoryId]=useState<string|null>(null);
 const [showNew,setShowNew]=useState(false);
 const [employeeDraft,setEmployeeDraft]=useState<EmployeeAccountData|null>(null);
 const [newLogin,setNewLogin]=useState("");
 const [newName,setNewName]=useState("");
 const [newPass,setNewPass]=useState("");
 const [newTelegram,setNewTelegram]=useState("");
 const [newTelegramId,setNewTelegramId]=useState("");
 const [newEmployeeRole,setNewEmployeeRole]=useState("pending");
 const authLockQuery=useQuery({
  queryKey:["security","account-locks"],
  queryFn:()=>gateway<AccountSecurityStatus[]>("account_security_list"),
  enabled:tab==="staff"&&(isManager||isTechnician),
  staleTime:10_000,refetchInterval:30_000,
 });
 const accountLocks=useMemo(()=>new Map((authLockQuery.data??[]).map(row=>[row.user_id,row])),[authLockQuery.data]);
 const unlockAccount=async(employee:Profile)=>{
  if(!isTechnician)return;
  if(!window.confirm(`Разблокировать учётную запись «${employee.full_name??employee.login??"сотрудника"}»? Счётчик ошибок будет сброшен.`))return;
  setBusy(`unlock-${employee.id}`);
  try{
   await gateway("account_security_unlock",{user_id:employee.id});
   await authLockQuery.refetch();
   toast.success("Блокировка снята. Счётчик неудачных входов сброшен.");
  }catch(error){
   toast.error(error instanceof Error?error.message:"Не удалось разблокировать сотрудника");
  }finally{setBusy(null)}
 };
 /** The checkbox reflects effective access (manual active AND no security lock).
  * Only Superuser may lift a security lock; a regular manager cannot bypass it.
  * A normal manual activation/deactivation keeps its existing RBAC checks.
  */
 const setEmployeeAccess=async(employee:Profile,makeActive:boolean,lock:AccountSecurityStatus)=>{
  if(employee.id===me.id || busy)return;
  const isLocked=lock.is_locked;
  if(isLocked){
   if(!isRoot || !makeActive)return;
   if(!window.confirm(`Разблокировать «${employee.full_name??employee.login??"сотрудника"}» и восстановить доступ? Счётчик ошибок входа будет сброшен.`))return;
  }else if(!isManager)return;
  setBusy(`access-${employee.id}`);
  try{
   if(isLocked){
    // Server performs the unlock and profile activation atomically.
    await gateway("account_security_activate",{user_id:employee.id});
   }else{
    await manageEmployee(employee.id,employee.role,makeActive);
   }
   await Promise.all([
    qc.invalidateQueries({queryKey:qk.profiles}),
    authLockQuery.refetch(),
   ]);
   toast.success(isLocked
    ?"Учётная запись разблокирована и активирована"
    :makeActive?"Доступ сотрудника включён":"Доступ сотрудника отключён");
  }catch(error){
   toast.error(error instanceof Error?error.message:"Не удалось изменить доступ сотрудника");
  }finally{
   setBusy(null);
  }
 };
 const [passwordResetId,setPasswordResetId]=useState<string|null>(null);
 const [passwordResetValue,setPasswordResetValue]=useState("");
 const submitPasswordReset=async(userId:string)=>{
  if(passwordResetValue.length<10){toast.error("Пароль должен содержать минимум 10 символов");return;}
  setBusy("password-reset");
  try {
   await resetEmployeePassword(userId,passwordResetValue);
   setPasswordResetId(null);setPasswordResetValue("");
   toast.success("Пароль обновлён. Все сессии сотрудника закрыты. Блокировка входа, если есть, не снята.");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось сбросить пароль");}
  finally{setBusy(null)}
 };
 const saveNewEmployee=async()=>{
  if(!newLogin.trim()||!newName.trim()||newPass.length<10){toast.error("Нужен логин, имя и пароль от 10 символов");return;}
  if(!isValidTelegramId(newTelegramId)){toast.error("Telegram Id должен содержать от 1 до 20 цифр");return;}
  setBusy("new-employee");
  try {
   await createEmployee({login:newLogin.trim().toLowerCase(),full_name:newName.trim(),
      password:newPass,telegram:newTelegram,telegram_id:newTelegramId.trim(),role:newEmployeeRole});
   await qc.invalidateQueries({queryKey:qk.profiles});
   setShowNew(false);setNewLogin("");setNewName("");setNewPass("");setNewTelegram("");setNewTelegramId("");
   toast.success("Сотрудник создан без email");
  }catch(e){toast.error(e instanceof Error?e.message:"Ошибка создания сотрудника");}
  finally{setBusy(null)}
 };
 const openEmployeeData=(employee:Profile)=>setEmployeeDraft({
  user_id:employee.id,full_name:employee.full_name??"",
  telegram:employee.telegram??"",telegram_id:employee.telegram_id??"",
 });
 const saveEmployeeData=async()=>{
  if(!employeeDraft)return;
  const full_name=employeeDraft.full_name.trim(),
   telegram=employeeDraft.telegram.trim(),telegramId=employeeDraft.telegram_id.trim();
  if(full_name.length<2||full_name.length>160){toast.error("ФИО должно содержать 2–160 символов");return;}
  if(telegram.length>100){toast.error("Telegram не должен превышать 100 символов");return;}
  if(!isValidTelegramId(telegramId)){toast.error("Telegram Id должен содержать от 1 до 20 цифр");return;}
  setBusy("employee-data");
  try{
   const result=await updateEmployeeAccount({user_id:employeeDraft.user_id,full_name,telegram,telegram_id:telegramId});
   await qc.invalidateQueries({queryKey:qk.profiles});
   if(result.id===me.id){
    await qc.invalidateQueries({queryKey:qk.profile(me.id)});
    refetchProfile();
   }
   setEmployeeDraft(null);toast.success("Данные сотрудника обновлены");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось обновить данные сотрудника");}
  finally{setBusy(null);}
 };
 const rolesQuery=useQuery({
  queryKey:ROLES_KEY, queryFn:async()=>{
   return gateway<AppRole[]>("roles");
  },staleTime:15_000
 });
 const roleCategoriesQuery=useQuery({
  queryKey:ROLE_CATEGORIES_KEY,
  queryFn:()=>gateway<RoleCategory[]>("role_categories"),
  enabled:isRoot&&tab==="roles",staleTime:15_000,
 });
 const permsQuery=useQuery({
  queryKey:PERMS_KEY,queryFn:async()=>{
   return gateway<AppPermission[]>("permissions");
  },enabled:isRoot
 });
 const grantsQuery=useQuery({
  queryKey:ASSIGN_KEY,queryFn:async()=>{
   return gateway<AppRolePermission[]>("role_grants");
  },enabled:isRoot
 });
 const auditQuery=useQuery({
  queryKey:["rbac","audit"],queryFn:async()=>{
   return gateway<{id:number;actor_id:string;action:string;subject:string;created_at:string}[]>("role_audit");
  },enabled:isRoot&&tab==="roles"
 });
 const groups=useMemo(()=>{
  const m=new Map<string,AppPermission[]>();
  for(const p of permsQuery.data??[])m.set(p.group_name,[...(m.get(p.group_name)??[]),p]);
  return [...m.entries()];
 },[permsQuery.data]);
 const editableRoles=(rolesQuery.data??[]).filter(r=>r.active||r.slug==="pending");
 const orderedRoleCategories=useMemo(()=>sortRoleCategories(roleCategoriesQuery.data??[]),[roleCategoriesQuery.data]);
 const roleSections=useMemo(
  ()=>groupRolesByCategory(rolesQuery.data??[],roleCategoriesQuery.data??[],grantsQuery.data??[],"name",roleSearch),
  [rolesQuery.data,roleCategoriesQuery.data,grantsQuery.data,roleSearch],
 );
 const permissionGroupsByKey=useMemo(
  ()=>new Map((permsQuery.data??[]).map(p=>[p.key,p.group_name])),
  [permsQuery.data],
 );
 const editRole=(r:AppRole)=>{
  const permissions=(grantsQuery.data??[]).filter(x=>x.role_slug===r.slug).map(x=>x.permission_key);
  setDraft({slug:r.slug,name:r.name,description:r.description,active:r.active,permissions,workflowColumns:normalizeWorkflowColumns(r.workflow_columns??[]),categoryId:r.role_category_id,isNew:false});
 };
 const newRole=()=>setDraft({slug:"",name:"",description:"",active:true,permissions:[],workflowColumns:[],categoryId:null,isNew:true});
 const changeGrant=(key:string,yes:boolean)=>setDraft(d=>{
  if(!d)return d;
  const permissions=new Set(d.permissions);
  if(yes){
   if(key.startsWith("catalog."))permissions.add("catalog.view");
   if(key==="analytics.rejections")permissions.add("analytics.view");
   permissions.add(key);
  }else if(key==="catalog.view"){
   for(const grant of permissions)if(grant.startsWith("catalog."))permissions.delete(grant);
  }else {
   permissions.delete(key);
   if(key==="analytics.view")permissions.delete("analytics.rejections");
  }
  return {...d,permissions:[...permissions]};
 });
 const changeWorkflowColumn=(id:WorkflowColumnId,show:boolean)=>setDraft(d=>d?{
  ...d,workflowColumns:WORKFLOW_COLUMN_IDS.filter(column=>column===id?show:d.workflowColumns.includes(column)),
 }:d);
 const saveRole=async()=>{
  if(!draft||!isRoot)return;
  if(!/^[a-z][a-z0-9_]{2,39}$/.test(draft.slug)){toast.error("Код роли: 3–40 латинских букв, цифры и _");return;}
  if(draft.name.trim().length<2){toast.error("Введите название роли");return;}
  setBusy("role");
  try{
   await manageRole({action:draft.isNew?"create":"update",slug:draft.slug,name:draft.name.trim(),description:draft.description,permissions:draft.permissions,active:draft.active,workflow_columns:draft.workflowColumns,role_category_id:draft.categoryId});
   await Promise.all([qc.invalidateQueries({queryKey:ROLES_KEY}),qc.invalidateQueries({queryKey:ROLE_CATEGORIES_KEY}),qc.invalidateQueries({queryKey:ASSIGN_KEY}),qc.invalidateQueries({queryKey:["rbac","audit"]}),qc.invalidateQueries({queryKey:["my-role-permissions"]})]);
   setDraft(null);toast.success("Роль, права и доступные колонки сохранены");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось сохранить роль");}finally{setBusy(null)}
 };
 const deleteRole=async()=>{
  if(!draft||draft.isNew||!isRoot)return;
  const role=rolesQuery.data?.find(r=>r.slug===draft.slug);
  if(!role||role.is_system)return;
  if(!window.confirm(`Удалить роль «${draft.name}»? Только если она никому не назначена.`))return;
  setBusy("role");
  try{
   await manageRole({action:"delete",slug:draft.slug,name:draft.name,description:draft.description,permissions:[],active:draft.active,workflow_columns:draft.workflowColumns,role_category_id:draft.categoryId});
   setDraft(null);
   await Promise.all([qc.invalidateQueries({queryKey:ROLES_KEY}),qc.invalidateQueries({queryKey:ASSIGN_KEY}),qc.invalidateQueries({queryKey:["rbac","audit"]})]);
   toast.success("Роль удалена");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось удалить роль");}finally{setBusy(null)}
 };

 const refreshRoleCategories=async()=>{
  await Promise.all([
   qc.invalidateQueries({queryKey:ROLE_CATEGORIES_KEY}),
   qc.invalidateQueries({queryKey:ROLES_KEY}),
   qc.invalidateQueries({queryKey:["rbac","audit"]}),
  ]);
 };
 const createRoleCategory=async()=>{
  const name=newRoleCategory.trim();
  if(name.length<2||name.length>60){toast.error("Название категории должно содержать от 2 до 60 символов");return;}
  setCategoryBusy(true);
  try {
   await manageRoleCategory({action:"create",name});
   setNewRoleCategory("");
   await refreshRoleCategories();
   toast.success("Категория создана");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось создать категорию");}
  finally{setCategoryBusy(false);}
 };
 const renameRoleCategory=async(id:string)=>{
  const name=editingCategoryName.trim();
  if(name.length<2||name.length>60){toast.error("Название категории должно содержать от 2 до 60 символов");return;}
  setCategoryBusy(true);
  try {
   await manageRoleCategory({action:"rename",id,name});
   setEditingRoleCategory(null);
   await refreshRoleCategories();
   toast.success("Категория переименована");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось переименовать категорию");}
  finally{setCategoryBusy(false);}
 };
 const deleteRoleCategory=async(category:RoleCategory)=>{
  if(!window.confirm(`Удалить категорию «${category.name}»? Роли из неё переместятся в «Общая».`))return;
  setCategoryBusy(true);
  try {
   await manageRoleCategory({action:"delete",id:category.id});
   if(draft?.categoryId===category.id)setDraft({...draft,categoryId:null});
   setEditingRoleCategory(null);
   await refreshRoleCategories();
   toast.success("Категория удалена, роли перемещены в «Общая»");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось удалить категорию");}
  finally{setCategoryBusy(false);}
 };
 const reorderCategories=async(movedId:string,targetId:string)=>{
  if(categoryBusy||movedId===targetId)return;
  const current=orderedRoleCategories;
  const reordered=reorderRoleCategories(current,movedId,targetId);
  if(reordered.every((item,index)=>item.id===current[index]?.id))return;
  setCategoryBusy(true);
  // Move immediately on the page; restore previous order if the server rejects it.
  qc.setQueryData<RoleCategory[]>(ROLE_CATEGORIES_KEY,reordered);
  try {
   await manageRoleCategory({action:"reorder",ids:reordered.map(category=>category.id)});
   await qc.invalidateQueries({queryKey:ROLE_CATEGORIES_KEY});
   await qc.invalidateQueries({queryKey:["rbac","audit"]});
   toast.success("Порядок категорий сохранён");
  }catch(e){
   qc.setQueryData<RoleCategory[]>(ROLE_CATEGORIES_KEY,current);
   toast.error(e instanceof Error?e.message:"Не удалось сохранить порядок категорий");
   await qc.invalidateQueries({queryKey:ROLE_CATEGORIES_KEY});
  }finally{setCategoryBusy(false);}
 };
 const moveRoleCategory=async(role:AppRole,categoryId:string|null)=>{
  if(categoryBusy||role.role_category_id===categoryId)return;
  setCategoryBusy(true);
  try {
   await manageRoleCategory({action:"move",role_slug:role.slug,id:categoryId??""});
   if(draft?.slug===role.slug)setDraft({...draft,categoryId});
   await refreshRoleCategories();
   toast.success("Роль перемещена");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось переместить роль");}
  finally{setCategoryBusy(false);}
 };
 const update=(p:Profile,data:{role:Role})=>setChanges(prev=>({...prev,[p.id]:data}));
 const saveEmployee=async(p:Profile)=>{
  const c=changes[p.id];if(!c)return;
  setBusy(p.id);
  try{
   await manageEmployee(p.id,c.role,p.active);
   await qc.invalidateQueries({queryKey:qk.profiles});
   if(p.id===me.id){await qc.invalidateQueries({queryKey:qk.profile(me.id)});await qc.invalidateQueries({queryKey:["my-role-permissions"]});}
   setChanges(prev=>{const next={...prev};delete next[p.id];return next});
   toast.success("Роль сотрудника обновлена");
  }catch(e){toast.error(e instanceof Error?e.message:"Не удалось изменить сотрудника");}finally{setBusy(null)}
 };
 if(!isManager&&!isRoot&&!isTechnician)return <div>Недостаточно прав для управления сотрудниками</div>;
 if(profiles.isPending||rolesQuery.isPending)return <LoadingState/>;
 if(profiles.error||rolesQuery.error)return <ErrorState error={profiles.error??rolesQuery.error} onRetry={()=>{profiles.refetch();rolesQuery.refetch()}}/>;
 return <div className="space-y-5">
  <div className="flex justify-end">
   {isRoot&&tab==="roles"&&<Button onClick={newRole}>Создать роль</Button>}
   {tab==="staff"&&isManager&&<Button onClick={()=>setShowNew(true)}>Создать сотрудника</Button>}
  </div>
  {tab==="staff"&&<div className="space-y-2">
   <EntityFormDialog
    open={showNew&&isManager}
    onOpenChange={open=>{
     if(busy!=="new-employee"){
      setShowNew(open);
      if(!open)setNewPass("");
     }
    }}
    busy={busy==="new-employee"}
    title="Новый сотрудник"

    footer={<>
     <Button type="button" variant="outline" disabled={busy==="new-employee"}
       onClick={()=>{setShowNew(false);setNewPass("");}}>Отмена</Button>
     <Button type="submit" form="new-employee-form" disabled={busy==="new-employee"}>Создать сотрудника</Button>
    </>}
   >
    <form id="new-employee-form" className="space-y-4" onSubmit={event=>{event.preventDefault();void saveNewEmployee();}}>
     <div className="grid gap-3 sm:grid-cols-2">
      <label className="space-y-1 text-sm">Логин (латиницей)
       <Input required value={newLogin} onChange={e=>setNewLogin(e.target.value)} placeholder="ivanov"/>
      </label>
      <label className="space-y-1 text-sm">ФИО
       <Input required value={newName} onChange={e=>setNewName(e.target.value)}/>
      </label>
      <PasswordGeneratorField label="Пароль от 10 символов" value={newPass}
       onChange={setNewPass} disabled={busy==="new-employee"}/>
      <label className="space-y-1 text-sm">Telegram
       <Input value={newTelegram} onChange={e=>setNewTelegram(e.target.value)}/>
      </label>
      <label className="space-y-1 text-sm">Telegram Id (необязательно)
       <Input aria-label="Telegram Id (создание)" inputMode="numeric" maxLength={20}
        value={newTelegramId} placeholder="123456789" onChange={e=>setNewTelegramId(e.target.value)}/>
      </label>
     </div>
     <label className="block space-y-1 text-sm">Роль
      <select className="block w-full rounded-md border bg-background p-2" value={newEmployeeRole} onChange={e=>setNewEmployeeRole(e.target.value)}>
       {editableRoles.filter(r=>isRoot || (hasPermission(me,"employees.manage")
        ? !["superuser","technical_specialist"].includes(r.slug)
        : ["pending","sales_manager"].includes(r.slug))).map(r=><option key={r.slug} value={r.slug}>{r.name}</option>)}
      </select>
     </label>
    </form>
   </EntityFormDialog>
   <EntityFormDialog
    open={!!employeeDraft}
    onOpenChange={open=>{if(!open&&busy!=="employee-data")setEmployeeDraft(null);}}
    busy={busy==="employee-data"}
    title="Изменение данных сотрудника"

    footer={<>
     <Button variant="outline" type="button" disabled={busy==="employee-data"} onClick={()=>setEmployeeDraft(null)}>Отмена</Button>
     <Button type="submit" form="employee-data-form" disabled={busy==="employee-data"}>Сохранить изменения</Button>
    </>}
   >
    {employeeDraft&&<form id="employee-data-form" className="space-y-4"
      onSubmit={event=>{event.preventDefault();void saveEmployeeData();}}>
     <label className="block space-y-1 text-sm">ФИО
      <Input required maxLength={160} value={employeeDraft.full_name}
       onChange={event=>setEmployeeDraft({...employeeDraft,full_name:event.target.value})}/>
     </label>
     <label className="block space-y-1 text-sm">Telegram
      <Input maxLength={100} placeholder="@username" value={employeeDraft.telegram}
       onChange={event=>setEmployeeDraft({...employeeDraft,telegram:event.target.value})}/>
     </label>
     <label className="block space-y-1 text-sm">Telegram Id (необязательно)
      <Input aria-label="Telegram Id (сотрудник)" inputMode="numeric" maxLength={20}
       value={employeeDraft.telegram_id} placeholder="123456789"
       onChange={event=>setEmployeeDraft({...employeeDraft,telegram_id:event.target.value})}/>
     </label>
    </form>}
   </EntityFormDialog>
   <EntityFormDialog
    open={isRoot&&!!passwordResetId}
    onOpenChange={open=>{
     if(!open&&busy!=="password-reset"){setPasswordResetId(null);setPasswordResetValue("");}
    }}
    busy={busy==="password-reset"}
    title="Сброс пароля сотрудника"
    description="Все сеансы сотрудника будут завершены. Блокировка входа сохранится."
    footer={<>
     <Button type="button" variant="outline" disabled={busy==="password-reset"}
      onClick={()=>{setPasswordResetId(null);setPasswordResetValue("");}}>Отмена</Button>
     <Button type="submit" form="password-reset-form"
      disabled={busy==="password-reset"||passwordResetValue.length<10}>
      {busy==="password-reset"?"Сохранение…":"Обновить пароль"}
     </Button>
    </>}
   >
    <form id="password-reset-form" className="space-y-3"
     onSubmit={event=>{event.preventDefault();if(passwordResetId)void submitPasswordReset(passwordResetId);}}>
     <PasswordGeneratorField label="Новый пароль сотрудника" value={passwordResetValue}
      onChange={setPasswordResetValue} disabled={busy==="password-reset"}
      placeholder="Не менее 10 символов"/>

    </form>
   </EntityFormDialog>
   <p className="text-sm text-muted-foreground">Статус «Активен» меняется сразу, а роль — после нажатия «Сохранить».</p>
   {authLockQuery.error && <p role="alert" className="text-sm text-destructive">
    Не удалось получить статусы блокировок. <button type="button" className="underline" onClick={()=>void authLockQuery.refetch()}>Повторить</button>
   </p>}
   {profiles.list.length===0&&<p className="rounded-lg border p-5 text-muted-foreground">Сотрудников пока нет.</p>}
   {profiles.list.map(p=>{
    const c=changes[p.id],selected=c?.role??p.role;
    const lock=accountLocks.get(p.id);
    const active=effectiveAccountActive(p.active,lock);
    const canEdit=isRoot || (hasPermission(me,"employees.manage")&&p.role!=="superuser") ||
     (hasPermission(me,"employees.manage_sales")&&["pending","sales_manager"].includes(p.role));
    const choices=editableRoles.filter(r=>isRoot||!["superuser","technical_specialist"].includes(r.slug)&&(hasPermission(me,"employees.manage")||["pending","sales_manager"].includes(r.slug)));
    return <div key={p.id} className="flex flex-wrap items-center gap-3 rounded-xl border bg-card p-4">
     <div className="min-w-40 flex-1 space-y-2">
      <p className="font-medium">{p.full_name||"Без имени"}</p>
      <p className="text-xs text-muted-foreground">Логин: {p.login??p.id}{p.telegram ? " · "+p.telegram : ""}{p.telegram_id ? " · Telegram Id: "+p.telegram_id : ""}
       {!p.active&&" · Отключён администратором"}
      </p>
      {!authLockQuery.error&&<AccountLockStatus status={accountLocks.get(p.id)}
       canUnlock={isTechnician} canActivate={isRoot}
       busy={busy===`unlock-${p.id}`} onUnlock={()=>void unlockAccount(p)}/>}
     </div>
     {isManager&&<select aria-label="Роль сотрудника" className="max-w-56 rounded-md border bg-background p-2 text-sm" value={selected} disabled={!canEdit} onChange={e=>update(p,{role:e.target.value})}>
      {choices.map(r=><option key={r.slug} value={r.slug}>{r.name}</option>)}
      {!choices.some(r=>r.slug===selected)&&<option value={selected}>{selected}</option>}
     </select>}
     {isManager&&<label className="flex items-center gap-2 text-sm">
      <input type="checkbox" aria-label={`Активен: ${p.full_name??p.login??p.id}`}
       checked={active} disabled={!canEdit||p.id===me.id||!lock||!!busy||(lock.is_locked&&!isRoot)}
       onChange={e=>{if(lock)void setEmployeeAccess(p,e.target.checked,lock);}}/>
      Активен
     </label>}
     {isManager&&<Button size="sm" disabled={!canEdit||!c||busy===p.id} onClick={()=>saveEmployee(p)}>Сохранить</Button>}
     {(isRoot||(hasPermission(me,"employees.manage")&&p.role!=="superuser"))&&
      <Button size="sm" variant="outline" disabled={!!busy} onClick={()=>openEmployeeData(p)}>Изменить данные</Button>}
     {isRoot&&<Button size="sm" variant="outline" disabled={!!busy}
      onClick={()=>{setPasswordResetId(p.id);setPasswordResetValue("");}}>Сбросить пароль</Button>}
    </div>
   })}
  </div>}
  {tab==="roles"&&isRoot&&<div className="space-y-5">
   <p className="text-sm text-muted-foreground">Superuser и Pending не редактируются здесь.</p>
   <div className="flex flex-wrap items-center justify-between gap-3">

    <Button type="button" variant="outline" onClick={()=>setRoleCategoryManagerOpen(true)}>
     Управление категориями
    </Button>
   </div>
   <EntityFormDialog
    open={roleCategoryManagerOpen}
    onOpenChange={open=>{
     if(categoryBusy)return;
     setRoleCategoryManagerOpen(open);
     if(!open){setEditingRoleCategory(null);setNewRoleCategory("");}
    }}
    busy={categoryBusy}
    title="Управление категориями ролей"

    footer={<Button type="button" variant="outline" disabled={categoryBusy}
     onClick={()=>{setRoleCategoryManagerOpen(false);setEditingRoleCategory(null);setNewRoleCategory("");}}>
      Закрыть
     </Button>}
   >
    <div className="space-y-5">
     <form className="space-y-2" onSubmit={event=>{event.preventDefault();void createRoleCategory();}}>
      <label className="block space-y-1 text-sm">
       Название новой категории
       <Input required value={newRoleCategory} maxLength={60} placeholder="Например, Производство"
        onChange={event=>setNewRoleCategory(event.target.value)} />
      </label>
      <Button type="submit" disabled={categoryBusy||!newRoleCategory.trim()}>Создать категорию</Button>
     </form>
     <div className="space-y-2 border-t pt-4">
      <h3 className="text-sm font-semibold">Порядок категорий</h3>
    {roleCategoriesQuery.isPending?<LoadingState label="Загружаем категории ролей…"/>:
     roleCategoriesQuery.error?<ErrorState error={roleCategoriesQuery.error} onRetry={()=>roleCategoriesQuery.refetch()}/>:
     <div className="space-y-2">
      <p className="text-xs text-muted-foreground">«Общая» закреплена первой. Остальные категории можно перетаскивать.</p>
      {orderedRoleCategories.map((cat,index)=>
       <div
        key={cat.id}
        onDragOver={event=>{
         if(!draggedCategoryId||draggedCategoryId===cat.id||categoryBusy)return;
         event.preventDefault();
         event.dataTransfer.dropEffect="move";
         setDropCategoryId(cat.id);
        }}
        onDragLeave={event=>{
         if(!event.currentTarget.contains(event.relatedTarget as Node|null))setDropCategoryId(null);
        }}
        onDrop={event=>{
         event.preventDefault();
         const moved=event.dataTransfer.getData("application/x-crm-role-category")||draggedCategoryId;
         setDropCategoryId(null);setDraggedCategoryId(null);
         if(moved)void reorderCategories(moved,cat.id);
        }}
        className={`flex flex-wrap items-center gap-2 rounded-md border px-3 py-2 transition-colors ${dropCategoryId===cat.id?"border-primary bg-accent/40 ring-2 ring-primary/20":""} ${draggedCategoryId===cat.id?"opacity-50":""}`}
       >
        <button
         type="button"
         draggable={!categoryBusy&&editingRoleCategory!==cat.id}
         disabled={categoryBusy||editingRoleCategory===cat.id}
         aria-label={`Переместить категорию ${cat.name}. Стрелки вверх и вниз меняют порядок.`}
         title="Перетащите для изменения позиции или нажмите стрелку вверх/вниз"
         className="cursor-grab rounded p-1 text-muted-foreground hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring active:cursor-grabbing disabled:cursor-default"
         onDragStart={event=>{
          setDraggedCategoryId(cat.id);
          event.dataTransfer.setData("application/x-crm-role-category",cat.id);
          event.dataTransfer.effectAllowed="move";
         }}
         onDragEnd={()=>{setDraggedCategoryId(null);setDropCategoryId(null);}}
         onKeyDown={event=>{
          if(event.key!=="ArrowUp"&&event.key!=="ArrowDown")return;
          event.preventDefault();
          const other=orderedRoleCategories[index+(event.key==="ArrowUp"?-1:1)];
          if(other)void reorderCategories(cat.id,other.id);
         }}
        >
         <GripVertical className="size-4" aria-hidden="true"/>
        </button>
        {editingRoleCategory===cat.id?(
         <form className="flex min-w-0 flex-1 flex-wrap gap-2" onSubmit={event=>{event.preventDefault();void renameRoleCategory(cat.id);}}>
          <Input aria-label={`Новое название категории ${cat.name}`} value={editingCategoryName} maxLength={60}
           onChange={event=>setEditingCategoryName(event.target.value)} className="min-w-36 flex-1"/>
          <Button size="sm" disabled={categoryBusy} type="submit">Сохранить</Button>
          <Button size="sm" variant="ghost" type="button" onClick={()=>setEditingRoleCategory(null)} disabled={categoryBusy}>Отмена</Button>
         </form>
        ):(
         <>
          <span className="min-w-24 flex-1 text-sm font-medium">{cat.name}</span>
          <Button type="button" size="sm" variant="outline" disabled={categoryBusy}
           onClick={()=>{setEditingRoleCategory(cat.id);setEditingCategoryName(cat.name);}}>Переименовать</Button>
          <Button type="button" size="sm" variant="ghost" disabled={categoryBusy}
           onClick={()=>{void deleteRoleCategory(cat);}}>Удалить</Button>
         </>
        )}
       </div>)}
     </div>}
     </div>
    </div>
   </EntityFormDialog>
   <div className="flex flex-wrap items-end gap-3 rounded-lg border bg-card p-3">
    <label className="min-w-48 flex-1 space-y-1 text-xs text-muted-foreground">
     Поиск роли
     <Input aria-label="Поиск по названию или коду роли" value={roleSearch}
      onChange={event=>setRoleSearch(event.target.value)} placeholder="Название или код…" className="h-9"/>
    </label>

   </div>
   {grantsQuery.isPending||permsQuery.isPending||roleCategoriesQuery.isPending?<LoadingState/>:
    grantsQuery.error||permsQuery.error||roleCategoriesQuery.error?
     <ErrorState error={grantsQuery.error??permsQuery.error??roleCategoriesQuery.error}/>:
    roleSections.length===0?<p className="rounded-lg border p-5 text-sm text-muted-foreground">
     По вашему запросу роли не найдены.
    </p>:
    <div className="space-y-6">
     {roleSections.map(section=><section key={section.id??"general"} aria-label={section.title} className="space-y-3">
      <div className="flex items-center gap-3">
       <h3 className="shrink-0 text-sm font-semibold">{section.title}
        <span className="ml-1 font-normal text-muted-foreground">({section.roles.length})</span>
       </h3>
       <div className="h-px flex-1 bg-border" aria-hidden="true"/>
      </div>
      <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">
       {section.roles.map(entry=>{
        const r=entry.role;
        const areas=[...new Set(entry.permissionKeys
         .map(key=>permissionGroupsByKey.get(key))
         .filter((group):group is string=>!!group))].sort((a,b)=>a.localeCompare(b,"ru"));
        return <div key={r.slug} className={`min-w-0 overflow-hidden rounded-lg border bg-card transition-colors ${draft?.slug===r.slug?"border-primary bg-accent/30":""}`}>
         <button type="button" onClick={()=>editRole(r)} aria-pressed={draft?.slug===r.slug}
          className="block w-full p-4 text-left transition-colors hover:bg-accent/30 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
          <div className="flex items-start justify-between gap-2">
           <strong className="text-sm">{r.name}</strong>
           <span className="text-xs text-muted-foreground">{r.is_system?"Системная":"Настраиваемая"}</span>
          </div>
          <p className="mt-1 font-mono text-xs text-muted-foreground">{r.slug}</p>
          <p className="mt-2 text-xs text-muted-foreground">
           {r.active?"Активна":"Отключена"} · {entry.permissionCount} разрешений · {r.workflow_columns?.length??0} колонок Kanban
          </p>
          <p className="mt-2 truncate border-t pt-2 text-xs text-muted-foreground"
           title={areas.length?areas.join(" · "):"Разрешения не назначены"}>
           {areas.length?`Направления: ${areas.slice(0,3).join(", ")}${areas.length>3?` и ещё ${areas.length-3}`:""}`:"Разрешения не назначены"}
          </p>
         </button>
         <label className="flex items-center justify-between gap-2 border-t px-3 py-2 text-xs text-muted-foreground">
          Переместить в
          <select aria-label={`Категория роли ${r.name}`}
           className="min-w-0 max-w-48 flex-1 rounded-md border bg-background px-2 py-1.5 text-xs text-foreground"
           value={r.role_category_id??""} disabled={categoryBusy}
           onChange={event=>{void moveRoleCategory(r,event.target.value||null);}}>
           <option value="">Общая</option>
           {(roleCategoriesQuery.data??[]).map(category=><option value={category.id} key={category.id}>{category.name}</option>)}
          </select>
         </label>
        </div>;
       })}
      </div>
     </section>)}
    </div>}
   <EntityFormDialog
    open={!!draft}
    onOpenChange={open=>{if(!open&&busy!=="role")setDraft(null);}}
    busy={busy==="role"}
    wide
    title={draft?.isNew?"Новая роль":`Редактирование роли: ${draft?.name??""}`}

    footer={<>
     <Button type="button" disabled={busy==="role"} onClick={()=>{void saveRole();}}>Сохранить роль</Button>
     <Button type="button" variant="outline" disabled={busy==="role"} onClick={()=>setDraft(null)}>Отмена</Button>
     {draft&&!draft.isNew&&!rolesQuery.data?.find(r=>r.slug===draft.slug)?.is_system&&
      <Button type="button" variant="destructive" disabled={busy==="role"} onClick={()=>{void deleteRole();}}>Удалить роль</Button>}
    </>}
   >
    {draft&&<div className="space-y-4">
    <div className="grid gap-3 md:grid-cols-2">
     <label className="space-y-1 text-sm">Код роли <Input disabled={!draft.isNew} value={draft.slug} onChange={e=>setDraft({...draft,slug:e.target.value.toLowerCase().replace(/[^a-z0-9_]/g,"")})} placeholder="content_reviewer"/></label>
     <label className="space-y-1 text-sm">Название <Input value={draft.name} onChange={e=>setDraft({...draft,name:e.target.value})} placeholder="Контент-ревьюер"/></label>
    </div>
    <label className="block space-y-1 text-sm">Категория роли
     <select aria-label="Категория редактируемой роли"
      className="block w-full rounded-md border bg-background p-2 text-sm"
      value={draft.categoryId??""} onChange={event=>setDraft({...draft,categoryId:event.target.value||null})}>
      <option value="">Общая</option>
      {(roleCategoriesQuery.data??[]).map(category=><option key={category.id} value={category.id}>{category.name}</option>)}
     </select>
    </label>
    <label className="block space-y-1 text-sm">Описание<Textarea value={draft.description} onChange={e=>setDraft({...draft,description:e.target.value})}/></label>
    <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.active} onChange={e=>setDraft({...draft,active:e.target.checked})}/>Роль активна</label>
    <section className="space-y-3 rounded-lg border p-4">
     <div className="flex flex-wrap items-start justify-between gap-3">
      <div>
       <h3 className="font-semibold">Доступные колонки</h3>
       <p className="mt-1 text-xs text-muted-foreground">Колонка открывает просмотр всех заявок своего этапа независимо от исполнителя. Действия требуют отдельных разрешений.</p>
      </div>
      <div className="flex gap-2">
       <Button type="button" variant="outline" size="sm" onClick={()=>setDraft({...draft,workflowColumns:[...WORKFLOW_COLUMN_IDS]})}>Все</Button>
       <Button type="button" variant="outline" size="sm" onClick={()=>setDraft({...draft,workflowColumns:[]})}>Снять все</Button>
      </div>
     </div>
     <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
      {WORKFLOW_COLUMNS.map(column=><label key={column.id}
        className="flex cursor-pointer items-center gap-2 rounded-md border bg-background px-3 py-2 text-sm">
       <input type="checkbox" checked={draft.workflowColumns.includes(column.id)}
        onChange={event=>changeWorkflowColumn(column.id,event.target.checked)}
        aria-label={`Показывать колонку ${column.group}: ${column.title}`}/>
       <span className="min-w-0"><span className="font-medium">{column.title}</span>
        <span className="block text-xs text-muted-foreground">{column.group}{column.kind==="archive"?" · Архив":""}</span>
       </span>
      </label>)}
     </div>
     <p className="text-xs text-muted-foreground">Выбрано {draft.workflowColumns.length} из {WORKFLOW_COLUMNS.length}. Superuser видит все.</p>
    </section>
    <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">Разрешения на действия</h3><div className="flex gap-2">
     <Button variant="outline" size="sm" onClick={()=>setDraft({...draft,permissions:(permsQuery.data??[]).filter(p=>p.key!=="security.unlock_accounts"||draft.slug==="technical_specialist").map(p=>p.key)})}>Выбрать все</Button>
     <Button variant="outline" size="sm" onClick={()=>setDraft({...draft,permissions:[]})}>Снять все</Button>
    </div></div>
    {permsQuery.isPending||grantsQuery.isPending?<LoadingState/>:permsQuery.error||grantsQuery.error?<ErrorState error={permsQuery.error??grantsQuery.error}/>:<div className="grid gap-4 lg:grid-cols-2">
      {groups.length===0 && <p className="text-sm text-muted-foreground">Справочник разрешений пуст.</p>}
      {groups.map(([group,perms])=><section key={group} className="rounded-lg border p-4 space-y-3">
       <h4 className="font-semibold">{group}</h4>
       {perms.map(p=><label key={p.key} className="flex cursor-pointer gap-3 text-sm">
        <input className="mt-1" type="checkbox" checked={draft.permissions.includes(p.key)} disabled={p.key==="security.unlock_accounts" && draft.slug!=="technical_specialist" && !draft.permissions.includes(p.key)} onChange={e=>changeGrant(p.key,e.target.checked)}/>
        <span title={p.key}>{p.label}{p.key==="security.unlock_accounts" && " (технический специалист)"}</span>
       </label>)}
      </section>)}
    </div>}
    <p className="text-xs text-muted-foreground">Действия могут зависеть от назначения и этапа заявки.</p>
    </div>}
   </EntityFormDialog>
   <section className="space-y-2"><h3 className="font-semibold">Последние изменения ролей</h3>
    {(auditQuery.data??[]).map(row=><p key={row.id} className="rounded-md border p-2 text-xs text-muted-foreground">{new Date(row.created_at).toLocaleString("ru-RU")} · {row.action} · {row.subject}</p>)}
    {!auditQuery.data?.length&&<p className="text-sm text-muted-foreground">Изменений пока нет</p>}
   </section>
  </div>}
 </div>;
}
