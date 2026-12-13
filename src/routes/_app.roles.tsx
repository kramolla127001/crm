import { createFileRoute,Link } from "@tanstack/react-router";
import { useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { EntityFormDialog } from "@/components/ui/entity-form-dialog";
import { Plus,Search,ShieldCheck,History,ChevronDown,ChevronUp } from "lucide-react";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { useMe } from "@/hooks/use-auth";
import { createProcessRole } from "@/lib/api/processes";
import { getRoleAdmin, renameRole, saveRoleGrant, toggleScope, grantProblem, operationScopeLabel, configuredGrant,configuredGrantSummary,roleOperationGroups,roleConfigurationWarnings,permissionDomain,
  type Grant, type AdminOperation, type AdminRole, type RoleAdminSnapshot } from "@/lib/api/role-admin";

export const Route = createFileRoute("/_app/roles")({component: RolesPage});
export function RolesPage() {
  const me=useMe();
  return me.active&&me.role==="superuser" ? <Workspace key={me.id} ownerId={me.id}/> : <p>Раздел доступен системному владельцу.</p>;
}
function Workspace({ownerId}:{ownerId:string}) {
  const client=useQueryClient();
  const queryKey=["crm-role-admin",ownerId];
  const query=useQuery({queryKey,queryFn:getRoleAdmin,retry:false,staleTime:0,refetchOnWindowFocus:false,refetchOnReconnect:false});
  const [selected,setSelected]=useState("");
  const [creating,setCreating]=useState(false);
  const [roleSearch,setRoleSearch]=useState("");
  const [sort,setSort]=useState<"name"|"permissions">("name");
  const [name,setName]=useState("");
  const [busy,setBusy]=useState(false);
  const [reload,setReload]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const running=useRef(false);
  const snapshot=query.data;
  const role=snapshot?.roles.find(r=>r.slug===selected&&r.slug!=="superuser"&&r.slug!=="pending");
  async function mutate(fn:()=>Promise<unknown>,message:string) {
    if(running.current||reload)return;
    running.current=true;setBusy(true);setError("");setNotice("");
    try {
      await fn();
      // Read back authoritative state. Never silently retry a mutation.
      await client.cancelQueries({queryKey});
      const next=await getRoleAdmin();
      client.setQueryData(queryKey,next);
      await client.invalidateQueries({queryKey:["crm-process-editor",ownerId]});
      await client.invalidateQueries({queryKey:["crm-admin-audit",ownerId]});
      await client.invalidateQueries({queryKey:["crm-organization",ownerId]});
      setNotice(message);
    } catch(e) {
      setError(e instanceof Error?e.message:"Не удалось сохранить настройки");
      setReload(true);
    } finally {running.current=false;setBusy(false);}
  }
  async function refresh() {
    if(running.current)return;
    running.current=true;setBusy(true);setError("");setNotice("");
    try {
      await client.cancelQueries({queryKey});
      client.setQueryData(queryKey,await getRoleAdmin());setReload(false);
    } catch(e) {setError(e instanceof Error?e.message:"Не удалось обновить настройки");setReload(true);}
    finally {running.current=false;setBusy(false);}
  }
  if(!snapshot&&query.isPending)return <LoadingState/>;
  if(query.isError||!snapshot)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
  const disabled=busy||reload||query.isFetching;
  const term=roleSearch.trim().toLocaleLowerCase("ru-RU");
  const count=(r:AdminRole)=>snapshot.operations.filter(o=>configuredGrant(r,o.key).scopes.length>0).length;
  const roles=snapshot.roles.filter(r=>r.slug!=="superuser"&&r.slug!=="pending");
  const visible=roles.filter(r=>!term||(r.name+" "+r.slug).toLocaleLowerCase("ru-RU").includes(term)).sort((a,b)=>(sort==="permissions"?count(b)-count(a):0)||a.name.localeCompare(b.name,"ru-RU")||a.slug.localeCompare(b.slug));
  const status=<>
    {error&&<p role="alert" className="rounded-md border border-destructive/50 p-3 text-sm text-destructive">{error}</p>}
    {notice&&<p role="status" className="rounded-md border bg-muted p-3 text-sm">{notice}</p>}
    {reload&&<div className="flex flex-wrap items-center gap-2 rounded-md border p-3 text-sm"><span>Перед повторной записью загрузите актуальные настройки.</span><Button disabled={busy} variant="outline" onClick={()=>void refresh()}>Обновить</Button></div>}
  </>;
  function close(){if(busy)return;setSelected("");setCreating(false);setName("");setNotice("");}
  function create(){if(disabled||name.trim().length<2)return;void mutate(async()=>{const v=await createProcessRole(name.trim(),snapshot!.configuration_revision);setSelected(v.role.slug);setCreating(false);setName("");},"Роль создана.");}
  return <div className="space-y-5">
    <div className="flex flex-wrap items-center justify-between gap-3"><PageHeader title="Роли и разрешения"/><div className="ml-auto flex flex-wrap gap-2">
      <Button asChild size="sm" variant="outline"><Link to="/admin-audit"><History className="size-4"/>Журнал настроек</Link></Button>
      <Button size="sm" disabled={disabled} onClick={()=>{setSelected("");setName("");setNotice("");setCreating(true);}}><Plus className="size-4"/>Новая роль</Button>
    </div></div>
    <p className="text-sm text-muted-foreground">Глобальные разрешения модулей отделены от действующих прав заявок. Системные роли защищены; новые роли не получают прав автоматически.</p>
    {!creating&&!role&&status}
    <div className="flex flex-wrap items-end gap-3 rounded-lg border bg-card p-3">
      <label className="min-w-48 flex-1 space-y-1 text-xs text-muted-foreground">Поиск роли
        <div className="relative"><Search className="pointer-events-none absolute left-3 top-2.5 size-4"/><Input aria-label="Поиск по названию или коду роли" className="h-9 pl-9" placeholder="Название или код…" value={roleSearch} onChange={e=>setRoleSearch(e.target.value)}/></div>
      </label>
      <label className="space-y-1 text-xs text-muted-foreground">Сортировка<select className="block h-9 rounded-md border bg-background px-2 text-sm text-foreground" value={sort} onChange={e=>setSort(e.target.value==="permissions"?"permissions":"name")}><option value="name">По названию</option><option value="permissions">По количеству разрешений</option></select></label>
    </div>
    <section aria-label="Пользовательские роли" className="space-y-3">
      <div className="flex items-center gap-3"><h2 className="shrink-0 text-sm font-semibold">Пользовательские роли <span className="font-normal text-muted-foreground">({visible.length})</span></h2><div className="h-px flex-1 bg-border" aria-hidden="true"/></div>
      {!visible.length?<p className="rounded-lg border p-5 text-sm text-muted-foreground">{roles.length?"По вашему запросу роли не найдены.":"Пользовательских ролей пока нет."}</p>:
      <div className="grid gap-3 md:grid-cols-2 xl:grid-cols-3">{visible.map(r=>{
        const areas=[...new Set(snapshot.operations.filter(o=>configuredGrant(r,o.key).scopes.length>0).map(o=>o.group))].sort((a,b)=>a.localeCompare(b,"ru"));
        return <button key={r.slug} type="button" aria-label={"Редактировать роль "+r.name} aria-pressed={selected===r.slug} disabled={disabled} onClick={()=>{setSelected(r.slug);setNotice("");}} className="min-w-0 overflow-hidden rounded-lg border bg-card p-4 text-left transition-colors hover:border-primary/50 hover:bg-accent/30 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:opacity-50">
          <div className="flex items-start justify-between gap-2"><strong className="break-words text-sm">{r.name}</strong><ShieldCheck className="size-4 shrink-0 text-muted-foreground"/></div>
          <p className="mt-1 break-all font-mono text-xs text-muted-foreground">{r.slug}</p>
          <p className="mt-2 text-xs text-muted-foreground">{r.active?"Активна":"Отключена"} · {count(r)} из {snapshot.operations.length} разрешений</p>
          <p className="mt-2 truncate border-t pt-2 text-xs text-muted-foreground" title={areas.join(" · ")}>{areas.length?"Направления: "+areas.slice(0,3).join(", ")+(areas.length>3?" и ещё "+(areas.length-3):""):"Разрешения не назначены"}</p>
        </button>;
      })}</div>}
    </section>
    {creating&&<EntityFormDialog open busy={busy} onOpenChange={open=>{if(!open)close();}} title="Новая роль" description="Код роли назначается сервером. Разрешения настраиваются после создания." footer={<><Button type="submit" form="new-canonical-role" disabled={disabled||name.trim().length<2}>Создать роль</Button><Button variant="outline" disabled={busy} onClick={close}>Отмена</Button></>}>
      {status}<form id="new-canonical-role" className="space-y-3" onSubmit={e=>{e.preventDefault();create();}}><label className="block text-sm">Название новой роли<Input className="mt-1" value={name} onChange={e=>setName(e.target.value)} maxLength={80} disabled={disabled}/></label></form>
    </EntityFormDialog>}
    {role&&<EntityFormDialog open wide busy={busy} onOpenChange={open=>{if(!open)close();}} title={"Редактирование роли: "+role.name} description="Настройки сохраняются отдельно для каждой операции с проверкой актуальной ревизии." footer={<Button variant="outline" disabled={busy} onClick={close}>Закрыть</Button>}>
      {status}
      <RoleEditor key={role.slug+":"+snapshot.configuration_revision} role={role} snapshot={snapshot} disabled={disabled}
        onRename={value=>void mutate(()=>renameRole(role.slug,value,snapshot.configuration_revision),"Название сохранено.")}
        onSave={grant=>void mutate(()=>saveRoleGrant(role.slug,grant,snapshot.configuration_revision),"Разрешение сохранено.")}/>
    </EntityFormDialog>}
  </div>;
}

function RoleEditor({role,snapshot,disabled,onRename,onSave}:{role:AdminRole;snapshot:RoleAdminSnapshot;disabled:boolean;onRename:(name:string)=>void;onSave:(grant:Grant)=>void}) {
  const [name,setName]=useState(role.name);
  const [operation,setOperation]=useState("");
  const [search,setSearch]=useState("");
  const [filter,setFilter]=useState<"all"|"granted"|"denied">("all");
  const groups=roleOperationGroups(snapshot,role,search,filter);
  const sections=[{domain:"global",title:"Глобальные разрешения",description:"Товары, хранилище, администрирование и аналитика. Пока показаны только операции, доступные через действующий серверный редактор."},{domain:"request",title:"Действующие права заявок",description:"Временно сохраняются на уровне роли до подключения персональной модели доступа в настройках досок."},{domain:"other",title:"Прочие операции",description:"Операции действующего серверного каталога."}] as const;
  const warnings=roleConfigurationWarnings(role,snapshot);
  return <section className="space-y-4">
    <div className="grid gap-3 sm:grid-cols-2"><label className="text-sm">Код роли<Input className="mt-1" value={role.slug} readOnly/></label><div className="space-y-1 text-sm"><p>Состояние</p><p className="rounded-md border bg-background px-3 py-2">{role.active?"Активна":"Отключена"}</p></div></div>
    <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();if(!disabled&&name.trim().length>=2&&name.trim()!==role.name)onRename(name.trim());}}>
      <label className="min-w-52 flex-1 text-sm">Название роли<Input className="mt-1" value={name} maxLength={80} disabled={disabled} onChange={e=>setName(e.target.value)}/></label>
      <Button type="submit" variant="outline" disabled={disabled||name.trim().length<2||name.trim()===role.name}>Сохранить название</Button>
    </form>
    <h2 className="font-semibold">Разрешения и области доступа</h2>
    <p className="text-sm text-muted-foreground">Для каждого действия задайте области доступа отдельно. Выбранные области объединяются по ИЛИ. Пустой выбор запрещает действие.</p>
    <p className="text-sm">Выдано {snapshot.operations.filter(o=>configuredGrant(role,o.key).scopes.length).length} из {snapshot.operations.length} поддерживаемых операций. Это конфигурация роли, не расчёт прав конкретного сотрудника.</p>
    <div className="flex flex-wrap gap-3"><label className="min-w-52 flex-1 text-sm">Поиск операций<Input value={search} onChange={e=>setSearch(e.target.value)} placeholder="Название или код" /></label>
      <label className="text-sm">Показать<select className="mt-1 block rounded-md border bg-background p-2" value={filter} onChange={e=>setFilter(e.target.value as "all"|"granted"|"denied")}><option value="all">Все операции</option><option value="granted">Выданные</option><option value="denied">Не выданные</option></select></label></div>
    {!groups.length&&<p className="text-sm text-muted-foreground">Нет операций по выбранному фильтру.</p>}
    {sections.map(section=>{
      const domainGroups=groups.map(group=>({...group,operations:group.operations.filter(o=>permissionDomain(o.key)===section.domain)})).filter(group=>group.operations.length);
      if(!domainGroups.length&&section.domain!=="global")return null;
      return <section key={section.domain} className="space-y-3">
      <div><h3 className="font-semibold">{section.title}</h3><p className="text-xs text-muted-foreground">{section.description}</p></div>
      {!domainGroups.length&&<p className="text-sm text-muted-foreground">Нет доступных операций по выбранному фильтру.</p>}
      <div className="grid items-start gap-3 lg:grid-cols-2">{domainGroups.map(group=><section key={group.group} className="space-y-3 rounded-lg border p-4">
      <h3 className="font-semibold">{group.group}</h3>
      {group.operations.map(o=>{
        const grant=configuredGrant(role,o.key),open=operation===o.key;
        return <div key={o.key} className="space-y-2 border-b pb-2 last:border-0 last:pb-0">
          <button type="button" aria-expanded={open} aria-label={"Настроить: "+o.label} disabled={disabled} onClick={()=>setOperation(open?"":o.key)} className="flex w-full items-start gap-3 rounded-md px-1 py-1 text-left text-sm hover:bg-accent/30 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
            <span aria-hidden="true" className={"mt-0.5 flex size-4 shrink-0 items-center justify-center rounded border "+(grant.scopes.length?"border-primary bg-primary text-primary-foreground":"border-input bg-background")}>{grant.scopes.length?"✓":""}</span>
            <span className="min-w-0 flex-1"><span className="block" title={o.key}>{o.label}</span><span className="block break-words text-xs text-muted-foreground">{configuredGrantSummary(grant,snapshot.processes)}</span></span>
            {open?<ChevronUp className="size-4 shrink-0 text-muted-foreground"/>:<ChevronDown className="size-4 shrink-0 text-muted-foreground"/>}
          </button>
          {open&&<GrantEditor key={o.key} operation={o} original={grant} snapshot={snapshot} disabled={disabled} onSave={onSave}/>}
        </div>;
      })}
    </section>)}</div></section>;
    })}
    {warnings.length>0&&<section className="space-y-1 rounded-md border p-3 text-sm"><h3 className="font-medium">Предупреждения конфигурации</h3>{warnings.map(w=><p key={w} className="text-muted-foreground">{w}</p>)}</section>}
    <p className="text-sm text-muted-foreground">Остальные операции появятся после подключения соответствующих серверных функций. Для перехода также необходимо разрешение конкретного перехода в конструкторе.</p>
  </section>;
}
function GrantEditor({operation,original,snapshot,disabled,onSave}:{operation:AdminOperation;original:Grant;snapshot:RoleAdminSnapshot;disabled:boolean;onSave:(g:Grant)=>void}) {
  const [grant,setGrant]=useState(original);
  const problem=grantProblem(grant,operation,snapshot.processes);
  const changed=JSON.stringify(grant)!==JSON.stringify(original);
  return <div className="space-y-3 rounded-md border bg-background p-3">
    <h4 className="text-xs font-medium text-muted-foreground">Области доступа</h4>
    <fieldset disabled={disabled} className="grid gap-2 sm:grid-cols-2">
      {operation.scopes.map(scope=><label key={scope} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={grant.scopes.includes(scope)} onChange={e=>setGrant(g=>toggleScope(g,scope,e.target.checked))}/>{operationScopeLabel(operation.key,scope)}</label>)}
    </fieldset>
    {operation.key==="tasks.create"&&<p className="text-sm text-muted-foreground">При создании назначение ещё отсутствует. Область «Созданные» допускает создание без команды и подразделения.</p>}
    {grant.scopes.includes("process")&&<fieldset disabled={disabled} className="space-y-2 rounded-md border p-3">
      <legend className="px-1 text-sm">Выберите процессы</legend>
      {snapshot.processes.length===0&&<p className="text-sm text-muted-foreground">Сначала создайте бизнес-процесс.</p>}
      {snapshot.processes.map(p=><label key={p.id} className="flex items-center gap-2 text-sm">
        <input type="checkbox" disabled={!p.active&&!grant.processes.includes(p.id)} checked={grant.processes.includes(p.id)}
          onChange={e=>setGrant(g=>({...g,processes:e.target.checked?[...new Set([...g.processes,p.id])]:g.processes.filter(id=>id!==p.id)}))}/>{p.name}{p.active?"":" (отключён)"}
      </label>)}
    </fieldset>}
    {problem&&<p className="text-sm text-destructive">{problem}</p>}
    <div className="flex flex-wrap gap-2">
      <Button type="button" disabled={disabled||!changed||!!problem} onClick={()=>onSave(grant)}>Сохранить разрешение</Button>
      <Button type="button" variant="outline" disabled={disabled||!grant.scopes.length} onClick={()=>setGrant({...grant,scopes:[],processes:[]})}>Снять все области</Button>
    </div>
  </div>;
}
