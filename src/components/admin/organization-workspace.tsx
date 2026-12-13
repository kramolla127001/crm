import { Link } from "@tanstack/react-router";
import { useState, useRef } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { PasswordGeneratorField } from "@/components/admin/password-generator-field";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { useMe } from "@/hooks/use-auth";
import {useSystemSettings} from "@/hooks/use-system-settings";
import {formatSystemTime} from "@/lib/api/system-settings";
import {isSystemOwner} from "@/lib/permissions";
import {EmployeeAdminScope} from "@/components/admin/employee-admin-scope";
import {EmployeeSecurityEditor} from "@/components/admin/employee-security-editor";
import {EmployeeBoardAccess} from "@/components/admin/employee-board-access";
import {EmployeeProfileEditor} from "@/components/admin/employee-profile-editor";
import {EmployeeGlobalPermissions} from "@/components/admin/employee-global-permissions";
import { getOrganization,saveUnit,setMembership,assignEmployeeRole,membershipActive,createEmployeeAccount,setEmployeeActive,employeeOnboardingEnabled,
 type OrgSnapshot,type UnitKind,type Employee } from "@/lib/api/organization";

export function OrganizationWorkspace({section}:{section:"organization"|"employees"}){
 const me=useMe();
 return isSystemOwner(me)?<Workspace key={me.id+":"+section} ownerId={me.id} section={section}/>:<p>Раздел доступен системному владельцу.</p>;
}
function Workspace({ownerId,section}:{ownerId:string;section:"organization"|"employees"}){
 const client=useQueryClient();
 const {timezone}=useSystemSettings();
 const key=["crm-organization",ownerId];
 const query=useQuery({queryKey:key,queryFn:getOrganization,retry:false,staleTime:0,gcTime:0,refetchOnMount:"always",refetchOnWindowFocus:false,refetchOnReconnect:false});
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
 const [employeeTab,setEmployeeTab]=useState<"profile"|"security"|"role"|"global"|"delegation"|"canvas">("profile");
 const [editorBusy,setEditorBusy]=useState(false);
 const [employeeSearch,setEmployeeSearch]=useState("");
 const [employeeStatus,setEmployeeStatus]=useState<"all"|"active"|"inactive"|"locked">("all");
 const [employeeRole,setEmployeeRole]=useState("");
 const [employeePage,setEmployeePage]=useState(0);
 const snapshot=query.data;
 // The configuration revision is shared across every administration editor.
 // Refresh the parent snapshot and invalidate all dependent projections.
 async function synchronize(){
  await client.cancelQueries({queryKey:key});
  client.setQueryData(key,await getOrganization());
  const prefixes=["profile","profiles","crm-employee-profile","crm-employee-security",
   "crm-global-overrides","crm-admin-scope","crm-admin-scoped-employees","crm-admin-audit","crm-employee-board-access","crm-board-acl",
   "crm-board-acl-detail","crm-role-admin","crm-process-editor","canonical-board-list",
   "canonical-active-board-list","canonical-board-view","canonical-board-cards",
   "canonical-request-detail","canonical-requests","canonical-create-options",
   "canonical-board-move-options","canonical-request-fields","canonical-participants",
   "canonical-handoff-candidates","canonical-history","canonical-wip-audit",
   "canonical-board-wip","crm-module-availability"];
  await Promise.all(prefixes.map(prefix=>client.invalidateQueries({queryKey:[prefix]})));
 }
 async function run(fn:()=>Promise<unknown>,message:string){
  if(running.current||reload)return;
  running.current=true;setBusy(true);setError("");setNotice("");
  let committed=false;
  try{
   await fn();committed=true;await synchronize();setNotice(message);
  }catch(e){setError((committed?"Изменение сохранено, но данные не обновлены. ":"")+(e instanceof Error?e.message:"Не удалось сохранить изменения"));setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 async function refresh(){
  if(running.current)return;running.current=true;setBusy(true);setError("");setNotice("");
  try{await synchronize();setReload(false);}
  catch(e){setError(e instanceof Error?e.message:"Не удалось загрузить данные");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 if(!snapshot&&query.isPending)return <LoadingState/>;
 if(query.isError||!snapshot)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const disabled=busy||reload||query.isFetching;
 const navigationLocked=disabled||editorBusy;
 const revision=snapshot.configuration_revision;
 const current=snapshot.employees.find(e=>e.id===employee);
 const term=employeeSearch.trim().toLocaleLowerCase("ru-RU");
 const roleLabel=(p:Employee)=>p.protected?"Системный владелец":p.role==="pending"?"Без бизнес-роли":snapshot.roles.find(r=>r.slug===p.role)?.name??p.role;
 const roleOptions=[...new Set(snapshot.employees.map(p=>p.role))].map(slug=>({slug,name:roleLabel(snapshot.employees.find(p=>p.role===slug)!)})).sort((a,b)=>a.name.localeCompare(b.name,"ru-RU"));
 const visibleEmployees=snapshot.employees.filter(p=>(employeeStatus==="all"||(employeeStatus==="active"&&p.active&&!p.locked)||(employeeStatus==="inactive"&&!p.active)||(employeeStatus==="locked"&&p.locked))&&(!employeeRole||p.role===employeeRole)&&(!term||[p.name,p.login??"",p.role,roleLabel(p)].some(value=>value.toLocaleLowerCase("ru-RU").includes(term))));
 const pageSize=25,lastPage=Math.max(0,Math.ceil(visibleEmployees.length/pageSize)-1),page=Math.min(employeePage,lastPage);
 const pageEmployees=visibleEmployees.slice(page*pageSize,(page+1)*pageSize);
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
   {employeeOnboardingEnabled?<EmployeeCreateForm disabled={navigationLocked} onCreate={(login,name,password)=>void run(async()=>{
    const created=await createEmployeeAccount(login,name,password,revision);
    setEmployee(created.id);setEmployeeTab("role");setEmployeeSearch("");setEmployeeStatus("all");setEmployeeRole("");setEmployeePage(0);
   },"Учётная запись создана в отключённом состоянии. Назначьте роль и активируйте сотрудника.")}/>:<p className="text-sm text-muted-foreground">Создание и активация сотрудников недоступны до отдельного релиза.</p>}

   <div className="grid gap-3 sm:grid-cols-3">
    <label className="text-sm">Поиск по ФИО, логину или роли<Input className="mt-1" value={employeeSearch} onChange={e=>{setEmployeeSearch(e.target.value);setEmployeePage(0);}} disabled={navigationLocked}/></label>
    <label className="text-sm">Роль<select className="mt-1 block w-full rounded-md border bg-background p-2" value={employeeRole} onChange={e=>{setEmployeeRole(e.target.value);setEmployeePage(0);}} disabled={navigationLocked}><option value="">Все роли</option>{roleOptions.map(r=><option key={r.slug} value={r.slug}>{r.name}</option>)}</select></label>
    <label className="text-sm">Статус<select className="mt-1 block w-full rounded-md border bg-background p-2" value={employeeStatus} onChange={e=>{const value=e.target.value;setEmployeeStatus(value==="active"||value==="inactive"||value==="locked"?value:"all");setEmployeePage(0);}} disabled={navigationLocked}><option value="all">Все</option><option value="active">Активные без блокировки</option><option value="inactive">Отключённые</option><option value="locked">Заблокированные</option></select></label>
   </div>
   <div className="flex flex-wrap gap-3 text-xs text-muted-foreground"><span>Всего: {snapshot.employees.length}</span><span>Активных: {snapshot.employees.filter(p=>p.active).length}</span><span>Отключённых: {snapshot.employees.filter(p=>!p.active).length}</span><span>Вход заблокирован: {snapshot.employees.filter(p=>p.locked).length}</span></div>
   <p className="text-sm text-muted-foreground">Найдено: {visibleEmployees.length} из {snapshot.employees.length}</p>
   {!pageEmployees.length?<p role="status" className="text-sm text-muted-foreground">По выбранным условиям сотрудники не найдены.</p>:<div className="overflow-x-auto rounded-md border"><table className="w-full text-sm"><thead className="bg-muted/40 text-left"><tr><th scope="col" className="p-3">Сотрудник</th><th scope="col" className="p-3">Роль</th><th scope="col" className="p-3">Статус</th><th scope="col" className="p-3">Действие</th></tr></thead><tbody>
    {pageEmployees.map(p=><tr key={p.id} className={p.id===employee?"border-t bg-accent/40":"border-t"}><td className="p-3"><p className="font-medium break-words">{p.name}</p><p className="break-all text-xs text-muted-foreground">{p.login??"—"}</p></td><td className="p-3">{roleLabel(p)}</td><td className="p-3"><p>{p.active?"Активен":"Отключён"}</p>{p.locked&&<p className="text-xs text-destructive">Вход заблокирован</p>}</td><td className="p-3"><Button size="sm" type="button" variant={p.id===employee?"default":"outline"} aria-pressed={p.id===employee} disabled={navigationLocked} onClick={()=>{if(employee!==p.id){setEmployee(p.id);setEmployeeTab("profile");}}}>{p.id===employee?"Выбран":"Открыть"}</Button></td></tr>)}
   </tbody></table></div>}
   {lastPage>0&&<div className="flex flex-wrap items-center gap-2"><Button variant="outline" type="button" disabled={navigationLocked||page===0} onClick={()=>setEmployeePage(page-1)}>Назад</Button><span className="text-sm text-muted-foreground">Страница {page+1} из {lastPage+1}</span><Button variant="outline" type="button" disabled={navigationLocked||page===lastPage} onClick={()=>setEmployeePage(page+1)}>Далее</Button></div>}
   {current&&!visibleEmployees.some(p=>p.id===current.id)&&<p className="text-xs text-muted-foreground">Открытая карточка не соответствует текущему фильтру. Она сохранена, чтобы не потерять черновик.</p>}
   {current&&<div className="space-y-3 rounded-md border bg-background p-3">
    <div className="flex flex-wrap items-center justify-between gap-2"><div><h3 className="font-semibold">{current.name}</h3><p className="text-sm text-muted-foreground">{roleLabel(current)} · {current.active?"Активен":"Отключён"}{current.locked?" · Вход заблокирован":""}</p></div><Button variant="outline" disabled={navigationLocked} onClick={()=>void refresh()}>Обновить карточку</Button></div>
    <dl className="grid gap-2 text-sm sm:grid-cols-2"><div><dt className="text-muted-foreground">Логин</dt><dd className="break-all">{current.login??"—"}</dd></div><div><dt className="text-muted-foreground">Дата создания</dt><dd>{current.created_at?formatSystemTime(current.created_at,timezone):"—"}</dd></div><div className="sm:col-span-2"><dt className="text-muted-foreground">ID сотрудника (UUID)</dt><dd className="break-all font-mono text-xs">{current.id}</dd></div></dl>
    <div role="group" aria-label="Разделы карточки сотрудника" className="flex flex-wrap gap-2">{([["profile","Профиль"],["security","Безопасность"],["role","Роль и членство"],["global","Глобальные права"],["delegation","Делегирование"],["canvas","Canvas"]] as const).filter(([id])=>!current.protected||id==="profile").map(([id,label])=><Button key={id} type="button" size="sm" variant={employeeTab===id?"default":"outline"} aria-pressed={employeeTab===id} disabled={navigationLocked} onClick={()=>setEmployeeTab(id)}>{label}</Button>)}</div>
    <p className="text-xs text-muted-foreground">Перед переходом в другой раздел сохраните несохранённые изменения. Ревизия настроек: {revision}.</p>
   </div>}
   {current&&employeeTab==="profile"&&<EmployeeProfileEditor key={current.id+":"+revision} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onRefresh={()=>void refresh()} onSave={(fn,message)=>void run(fn,message)}/>}
   {current?.protected&&<p className="text-sm text-muted-foreground">Учётная запись владельца защищена от изменений роли и членства.</p>}
   {current&&!current.protected&&employeeTab==="security"&&<EmployeeSecurityEditor key={current.id+":"+revision} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onRefresh={()=>void refresh()} onSave={(fn,message)=>void run(fn,message)}/>}
   {current&&!current.protected&&employeeTab==="role"&&<EmployeeEditor key={current.id+":"+revision} employee={current} snapshot={snapshot} disabled={disabled}
     onActive={active=>void run(()=>setEmployeeActive(current.id,active,revision),active?"Учётная запись активирована.":"Учётная запись отключена, сессии отозваны.")}
     onRole={role=>void run(()=>assignEmployeeRole(current.id,role,revision),"Роль сотрудника сохранена. Старые сессии отозваны.")}
     onMember={(k,id,active)=>void run(()=>setMembership({configuration_revision:revision,kind:k,unit_id:id,user_id:current.id,active}),"Членство сохранено.")}/>}
   {current&&!current.protected&&employeeTab==="global"&&<EmployeeGlobalPermissions key={current.id} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onSave={(fn,message)=>void run(fn,message)} onRefresh={()=>void refresh()}/>}
   {current&&!current.protected&&employeeTab==="delegation"&&<EmployeeAdminScope key={current.id+":"+revision} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onRefresh={()=>void refresh()} onSave={(fn,message)=>void run(fn,message)}/>}
   {current&&!current.protected&&employeeTab==="canvas"&&<EmployeeBoardAccess key={current.id} ownerId={ownerId} userId={current.id} revision={revision} disabled={disabled} onBusy={setEditorBusy} onSaved={refresh}/>}
   {snapshot.employees.every(p=>p.protected)&&<p className="text-sm text-muted-foreground">Пока нет других сотрудников.</p>}
  </section>}
 </div>;
}
function EmployeeEditor({employee,snapshot,disabled,onRole,onMember,onActive}:{employee:Employee;snapshot:OrgSnapshot;disabled:boolean;onRole:(role:string|null)=>void;onMember:(kind:UnitKind,id:string,active:boolean)=>void;onActive:(active:boolean)=>void}){
 const [role,setRole]=useState(employee.role==="pending"?"":employee.role);
 const roles=snapshot.roles.filter(r=>r.active);
 const known=roles.some(r=>r.slug===role);
 const old=employee.role==="pending"?"":employee.role;
 const roleValid=role===""?!employee.active:known;
 return <div className="space-y-4 rounded-md border bg-background p-4">
  <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();if(disabled||!roleValid||role===old)return;if(window.confirm("Изменить роль сотрудника? Его действующие сессии будут отозваны."))onRole(role||null);}}>
   <label className="min-w-52 flex-1 text-sm">Пользовательская роль<select className="mt-1 block w-full rounded-md border bg-background p-2" value={role} disabled={disabled} onChange={e=>setRole(e.target.value)}><option value="" disabled={employee.active}>Без бизнес-роли</option>{role&&!known&&<option value={role}>{role} (недоступная роль)</option>}{roles.map(r=><option key={r.slug} value={r.slug}>{r.name}</option>)}</select></label>
   <Button type="submit" disabled={disabled||!roleValid||role===old}>Назначить роль</Button>
  </form>
  <div className="flex flex-wrap items-center gap-3 border-t pt-3">
   <p className="text-sm">{employee.active?"Учётная запись активна":"Учётная запись отключена"}{employee.locked?" · Блокировка безопасности":""}</p>
   {employeeOnboardingEnabled&&<Button type="button" variant="outline" disabled={disabled||(!employee.active&&(employee.locked||!roles.some(r=>r.slug===employee.role)))}
    onClick={()=>{if(window.confirm(employee.active?"Отключить сотрудника и отозвать его сессии?":"Активировать учётную запись сотрудника?"))onActive(!employee.active);}}>
    {employee.active?"Отключить":"Активировать"}
   </Button>}
   {!employee.active&&employee.locked&&<p className="text-sm text-muted-foreground">Сначала устраните блокировку через отдельный механизм безопасности.</p>}
   {!employee.active&&!roles.some(r=>r.slug===employee.role)&&<p className="text-sm text-muted-foreground">Назначьте и сохраните активную бизнес-роль перед активацией.</p>}
   {!employee.active&&!employee.locked&&roles.some(r=>r.slug===employee.role)&&<p className="text-sm text-muted-foreground">Можно активировать без рабочих разрешений. Доступ к модулям и Canvas назначается отдельно.</p>}
  </div>
  <p className="text-sm text-muted-foreground">Изменение роли не активирует и не разблокирует учётную запись. Чтобы снять бизнес-роль, сначала отключите сотрудника. Членство и рабочие разрешения изменяются отдельно.</p>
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

