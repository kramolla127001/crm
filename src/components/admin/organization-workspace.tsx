import { Link } from "@tanstack/react-router";
import { useState, useRef } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { PasswordGeneratorField } from "@/components/admin/password-generator-field";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { useMe } from "@/hooks/use-auth";
import {gateway} from "@/lib/local-client";
import {EmployeeBoardAccess} from "@/components/admin/employee-board-access";
import {EmployeeProfileEditor} from "@/components/admin/employee-profile-editor";
import {EmployeeGlobalPermissions} from "@/components/admin/employee-global-permissions";
import { getOrganization,saveUnit,setMembership,assignEmployeeRole,membershipActive,createEmployeeAccount,setEmployeeActive,employeeOnboardingEnabled,
 type OrgSnapshot,type UnitKind,type Employee } from "@/lib/api/organization";

export function OrganizationWorkspace({section}:{section:"organization"|"employees"}){
 const me=useMe();
 return me.active&&me.role==="superuser"?<Workspace key={me.id+":"+section} ownerId={me.id} section={section}/>:<p>Раздел доступен системному владельцу.</p>;
}
function Workspace({ownerId,section}:{ownerId:string;section:"organization"|"employees"}){
 const client=useQueryClient();
 const key=["crm-organization",ownerId];
 const query=useQuery({queryKey:key,queryFn:getOrganization,retry:false,staleTime:0,refetchOnWindowFocus:false,refetchOnReconnect:false});
 const [busy,setBusy]=useState(false);
 const [reload,setReload]=useState(false);
 const [error,setError]=useState("");
 const [notice,setNotice]=useState("");
 const running=useRef(false);
 const [kind,setKind]=useState<UnitKind>("department");
 const [unit,setUnit]=useState("");
 const [parent,setParent]=useState("");
 const [name,setName]=useState("");
 const [employee,setEmployee]=useState("");
 const [employeeSearch,setEmployeeSearch]=useState("");
 const [employeeStatus,setEmployeeStatus]=useState<"all"|"active"|"inactive"|"locked">("all");
 const snapshot=query.data;
 async function run(fn:()=>Promise<unknown>,message:string){
  if(running.current||reload)return;
  running.current=true;setBusy(true);setError("");setNotice("");
  try{
   await fn();await client.cancelQueries({queryKey:key});
   client.setQueryData(key,await getOrganization());
   setNotice(message);
   void client.invalidateQueries({queryKey:["profile",ownerId]});
   void client.invalidateQueries({queryKey:["profiles"]});
   void client.invalidateQueries({queryKey:["crm-employee-profile",ownerId]});
   void client.invalidateQueries({queryKey:["crm-role-admin",ownerId]});
   void client.invalidateQueries({queryKey:["crm-process-editor",ownerId]});
  }catch(e){setError(e instanceof Error?e.message:"Не удалось сохранить изменения");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 async function refresh(){
  if(running.current)return;running.current=true;setBusy(true);setError("");setNotice("");
  try{await client.cancelQueries({queryKey:key});client.setQueryData(key,await getOrganization());await client.invalidateQueries({queryKey:["crm-employee-profile",ownerId]});setReload(false);}
  catch(e){setError(e instanceof Error?e.message:"Не удалось загрузить данные");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 if(!snapshot&&query.isPending)return <LoadingState/>;
 if(!snapshot)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const disabled=busy||reload||query.isFetching;
 const revision=snapshot.configuration_revision;
 const current=snapshot.employees.find(e=>e.id===employee);
 const term=employeeSearch.trim().toLocaleLowerCase("ru-RU");
 const visibleEmployees=snapshot.employees.filter(p=>(employeeStatus==="all"||(employeeStatus==="active"&&p.active&&!p.locked)||(employeeStatus==="inactive"&&!p.active)||(employeeStatus==="locked"&&p.locked))&&(!term||[p.name,p.role].some(value=>value.toLocaleLowerCase("ru-RU").includes(term))));
 const departments=snapshot.departments;
 const teams=snapshot.teams;
 const items=kind==="department"?departments:teams.filter(t=>t.department_id===parent);
 function resetUnit(next:UnitKind){setKind(next);setUnit("");setParent("");setName("");}
 return <div className="space-y-5">
  <PageHeader title={section==="employees"?"Сотрудники":"Организационная структура"}/>
  <p className="text-sm text-muted-foreground">{section==="employees"?"Учётные записи, роли, безопасность, членство и персональные глобальные разрешения.":"Подразделения, команды и роли независимы. Членство в команде не даёт автоматически доступ ко всему подразделению."}</p>
  <Link to={section==="employees"?"/organization":"/employees"} className="inline-flex text-sm font-medium text-primary underline-offset-4 hover:underline">{section==="employees"?"Организационная структура":"Управление сотрудниками"}</Link>
  {error&&<p role="alert" className="rounded-md border border-destructive/50 p-3 text-sm text-destructive">{error}</p>}
  {notice&&<p role="status" className="rounded-md border bg-muted p-3 text-sm">{notice}</p>}
  {reload&&<div className="flex items-center gap-3 rounded-md border p-3"><span>Обновите данные перед повторным сохранением.</span><Button variant="outline" disabled={busy} onClick={()=>void refresh()}>Обновить</Button></div>}
  {section==="organization"&&<section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">Подразделения и команды</h2>
   <div className="grid gap-3 md:grid-cols-2">{departments.map(d=><div key={d.id} className="rounded-md border bg-background p-3">
    <p className="font-medium">{d.name}{d.active?"":" (отключено)"}</p>
    <ul className="mt-2 space-y-1 text-sm text-muted-foreground">{teams.filter(t=>t.department_id===d.id).map(t=><li key={t.id}>{t.name}{t.active?"":" (отключена)"}</li>)}</ul>
   </div>)}</div>
   {!departments.length&&<p className="text-sm text-muted-foreground">Создайте первое подразделение.</p>}
   <form className="grid gap-3 sm:grid-cols-2" onSubmit={e=>{e.preventDefault();if(disabled||name.trim().length<2||(kind==="team"&&!parent))return;
    void run(async()=>{await saveUnit({configuration_revision:revision,kind,unit_id:unit||null,department_id:kind==="team"?parent:null,name:name.trim()});setUnit("");setName("");},"Организационная единица сохранена.");
   }}>
    <label className="text-sm">Тип<select className="mt-1 block w-full rounded-md border bg-background p-2" value={kind} disabled={disabled} onChange={e=>resetUnit(e.target.value==="team"?"team":"department")}><option value="department">Подразделение</option><option value="team">Команда</option></select></label>
    {kind==="team"&&<label className="text-sm">Подразделение<select className="mt-1 block w-full rounded-md border bg-background p-2" value={parent} disabled={disabled} onChange={e=>{setParent(e.target.value);setUnit("");setName("");}}><option value="">Выберите подразделение</option>{departments.filter(d=>d.active).map(d=><option key={d.id} value={d.id}>{d.name}</option>)}</select></label>}
    <label className="text-sm">Действие<select className="mt-1 block w-full rounded-md border bg-background p-2" value={unit} disabled={disabled} onChange={e=>{setUnit(e.target.value);setName(items.find(i=>i.id===e.target.value)?.name??"");}}><option value="">Создать новую запись</option>{items.map(i=><option key={i.id} value={i.id}>Переименовать: {i.name}</option>)}</select></label>
    <label className="text-sm">Название<Input className="mt-1" value={name} onChange={e=>setName(e.target.value)} maxLength={120} disabled={disabled}/></label>
    <div><Button type="submit" disabled={disabled||name.trim().length<2||(kind==="team"&&!parent)}>{unit?"Сохранить название":"Создать"}</Button></div>
   </form>
  </section>}
  {section==="employees"&&<section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">Учётные записи</h2>
   {employeeOnboardingEnabled?<EmployeeCreateForm disabled={disabled} onCreate={(login,name,password)=>void run(async()=>{
    const created=await createEmployeeAccount(login,name,password,revision);
    setEmployee(created.id);
   },"Учётная запись создана в отключённом состоянии. Назначьте роль и активируйте сотрудника.")}/>:<p className="text-sm text-muted-foreground">Создание и активация сотрудников недоступны до отдельного релиза.</p>}

   <div className="grid gap-3 sm:grid-cols-2"><label className="text-sm">Поиск по имени или роли<Input className="mt-1" value={employeeSearch} onChange={e=>{setEmployeeSearch(e.target.value);setEmployee("");}} disabled={disabled}/></label><label className="text-sm">Статус<select className="mt-1 block w-full rounded-md border bg-background p-2" value={employeeStatus} onChange={e=>{const value=e.target.value;setEmployeeStatus(value==="active"||value==="inactive"||value==="locked"?value:"all");setEmployee("");}} disabled={disabled}><option value="all">Все</option><option value="active">Активные</option><option value="inactive">Отключённые</option><option value="locked">Заблокированные</option></select></label></div>
   <p className="text-sm text-muted-foreground">Найдено: {visibleEmployees.length} из {snapshot.employees.length}</p>
   <label className="block text-sm">Сотрудник<select className="mt-1 block w-full rounded-md border bg-background p-2" value={employee} disabled={disabled} onChange={e=>setEmployee(e.target.value)}><option value="">Выберите сотрудника</option>{(current&&!visibleEmployees.some(p=>p.id===current.id)?[current,...visibleEmployees]:visibleEmployees).map(p=><option key={p.id} value={p.id}>{p.name}{p.protected?" (владелец)":!p.active?" (неактивен)":p.locked?" (заблокирован)":""}</option>)}</select></label>
   {current&&<EmployeeProfileEditor key={current.id+":"+revision} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onRefresh={()=>void refresh()} onSave={(fn,message)=>void run(fn,message)}/>}
   {current?.protected&&<p className="text-sm text-muted-foreground">Учётная запись владельца защищена от изменений роли и членства.</p>}
   {current&&!current.protected&&<AccountRecovery key={current.id+":"+revision} employee={current} disabled={disabled} onUnlock={()=>void run(()=>gateway("account_security_unlock",{user_id:current.id}),"Блокировка входа снята. Активность учётной записи не изменена.")} onReset={password=>void run(()=>gateway("reset_password",{user_id:current.id,new_password:password}),"Пароль сброшен.")}/>}
   {current&&!current.protected&&<EmployeeEditor key={current.id+":"+revision} employee={current} snapshot={snapshot} disabled={disabled}
     onActive={active=>void run(()=>setEmployeeActive(current.id,active,revision),active?"Учётная запись активирована.":"Учётная запись отключена, сессии отозваны.")}
     onRole={role=>void run(()=>assignEmployeeRole(current.id,role,revision),"Роль сотрудника сохранена. Старые сессии отозваны.")}
     onMember={(k,id,active)=>void run(()=>setMembership({configuration_revision:revision,kind:k,unit_id:id,user_id:current.id,active}),"Членство сохранено.")}/>}
   {current&&!current.protected&&<EmployeeGlobalPermissions key={current.id+":"+revision} ownerId={ownerId} userId={current.id} disabled={disabled} onSaved={()=>void refresh()}/>}
   {current&&!current.protected&&<EmployeeBoardAccess key={current.id} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onSaved={()=>void refresh()}/>}
   {snapshot.employees.every(p=>p.protected)&&<p className="text-sm text-muted-foreground">Пока нет других сотрудников.</p>}
  </section>}
 </div>;
}
function EmployeeEditor({employee,snapshot,disabled,onRole,onMember,onActive}:{employee:Employee;snapshot:OrgSnapshot;disabled:boolean;onRole:(role:string|null)=>void;onMember:(kind:UnitKind,id:string,active:boolean)=>void;onActive:(active:boolean)=>void}){
 const [role,setRole]=useState(employee.role==="pending"?"":employee.role);
 const roles=snapshot.roles.filter(r=>r.active);
 const known=roles.some(r=>r.slug===role);
 const old=employee.role==="pending"?"":employee.role;
 const roleValid=role===""||known;
 return <div className="space-y-4 rounded-md border bg-background p-4">
  <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();if(disabled||!roleValid||role===old)return;if(window.confirm("Изменить роль сотрудника? Его действующие сессии будут отозваны."))onRole(role||null);}}>
   <label className="min-w-52 flex-1 text-sm">Пользовательская роль<select className="mt-1 block w-full rounded-md border bg-background p-2" value={role} disabled={disabled} onChange={e=>setRole(e.target.value)}><option value="">Без бизнес-роли</option>{role&&!known&&<option value={role}>{role} (недоступная роль)</option>}{roles.map(r=><option key={r.slug} value={r.slug}>{r.name}</option>)}</select></label>
   <Button type="submit" disabled={disabled||!roleValid||role===old}>Назначить роль</Button>
  </form>
  <div className="flex flex-wrap items-center gap-3 border-t pt-3">
   <p className="text-sm">{employee.active?"Учётная запись активна":"Учётная запись отключена"}{employee.locked?" · Блокировка безопасности":""}</p>
   {employeeOnboardingEnabled&&<Button type="button" variant="outline" disabled={disabled||(!employee.active&&(employee.locked||!roles.some(r=>r.slug===employee.role)))}
    onClick={()=>{if(window.confirm(employee.active?"Отключить сотрудника и отозвать его сессии?":"Активировать учётную запись сотрудника?"))onActive(!employee.active);}}>
    {employee.active?"Отключить":"Активировать"}
   </Button>}
   {!employee.active&&employee.locked&&<p className="text-sm text-muted-foreground">Сначала устраните блокировку через отдельный механизм безопасности.</p>}
  </div>
  <p className="text-sm text-muted-foreground">Изменение роли не активирует и не разблокирует учётную запись. Членство изменяется отдельно.</p>
  {snapshot.departments.map(d=><div key={d.id} className="space-y-2 rounded-md border p-3">
   <label className="flex items-center gap-2 text-sm font-medium"><input type="checkbox" checked={membershipActive(snapshot,"department",d.id,employee.id)} disabled={disabled||(!d.active&&!membershipActive(snapshot,"department",d.id,employee.id))} onChange={e=>onMember("department",d.id,e.target.checked)}/>{d.name}</label>
   {snapshot.teams.filter(t=>t.department_id===d.id).map(t=><label className="ml-5 flex items-center gap-2 text-sm" key={t.id}><input type="checkbox" checked={membershipActive(snapshot,"team",t.id,employee.id)} disabled={disabled||((!d.active||!t.active)&&!membershipActive(snapshot,"team",t.id,employee.id))} onChange={e=>onMember("team",t.id,e.target.checked)}/>{t.name}</label>)}
  </div>)}
 </div>;
}

function EmployeeCreateForm({disabled,onCreate}:{disabled:boolean;onCreate:(login:string,name:string,password:string)=>void}){
 const [open,setOpen]=useState(false);
 const [login,setLogin]=useState("");
 const [name,setName]=useState("");
 const [password,setPassword]=useState("");
 const valid=/^[a-z][a-z0-9_.-]{2,39}$/.test(login.trim().toLowerCase())&&name.trim().length>=2&&name.trim().length<=160&&password.length>=12&&password.length<=256;
 function close(){setPassword("");setLogin("");setName("");setOpen(false);}
 return <div className="space-y-3 rounded-md border bg-background p-3">
  {!open?<Button type="button" variant="outline" disabled={disabled} onClick={()=>setOpen(true)}>Создать сотрудника</Button>:
   <form className="space-y-3" onSubmit={e=>{e.preventDefault();if(disabled||!valid)return;
    const values=[login.trim().toLowerCase(),name.trim(),password] as const;
    close();onCreate(...values);
   }}>
    <p className="text-sm text-muted-foreground">Аккаунт будет отключён до отдельной активации. Сохраните пароль в безопасном месте перед отправкой. Пароль не будет показан повторно.</p>
    <label className="block text-sm">Логин<Input className="mt-1" autoComplete="off" maxLength={40} value={login} disabled={disabled} onChange={e=>setLogin(e.target.value)}/></label>
    <label className="block text-sm">Имя сотрудника<Input className="mt-1" maxLength={160} value={name} disabled={disabled} onChange={e=>setName(e.target.value)}/></label>
    <PasswordGeneratorField label="Пароль" placeholder="Не менее 12 символов" value={password} onChange={setPassword} disabled={disabled}/>
    <div className="flex gap-2"><Button type="submit" disabled={disabled||!valid}>Создать отключённый аккаунт</Button><Button type="button" variant="outline" disabled={disabled} onClick={close}>Отмена</Button></div>
   </form>}
 </div>;
}

function AccountRecovery({employee,disabled,onUnlock,onReset}:{employee:Employee;disabled:boolean;onUnlock:()=>void;onReset:(password:string)=>void}){
 const [password,setPassword]=useState("");
 return <details className="space-y-3 rounded-md border p-3"><summary className="cursor-pointer font-medium">Безопасность учётной записи</summary>
  {employee.locked&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>{if(window.confirm("Снять блокировку входа без активации сотрудника?"))onUnlock();}}>Разблокировать вход</Button>}
  <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();if(!disabled&&password.length>=12&&password.length<=256&&window.confirm("Сбросить пароль сотрудника?")){onReset(password);setPassword("");}}}>
   <label className="text-sm">Новый пароль<Input className="mt-1" type="password" autoComplete="new-password" value={password} maxLength={256} disabled={disabled} onChange={e=>setPassword(e.target.value)}/></label>
   <Button type="submit" variant="outline" disabled={disabled||password.length<12||password.length>256}>Сбросить пароль</Button>
  </form>
 </details>;
}
