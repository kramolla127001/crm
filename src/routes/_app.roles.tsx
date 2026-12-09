import { createFileRoute } from "@tanstack/react-router";
import { useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { useMe } from "@/hooks/use-auth";
import { createProcessRole } from "@/lib/api/processes";
import { getRoleAdmin, renameRole, saveRoleGrant, toggleScope, grantProblem, operationScopeLabel, configuredGrant,configuredGrantSummary,roleOperationGroups,roleConfigurationWarnings,
  type Grant, type AdminOperation, type AdminRole, type RoleAdminSnapshot } from "@/lib/api/role-admin";

export const Route = createFileRoute("/_app/roles")({component: RolesPage});
function RolesPage() {
  const me=useMe();
  return me.active&&me.role==="superuser" ? <Workspace key={me.id} ownerId={me.id}/> : <p>Раздел доступен системному владельцу.</p>;
}
function Workspace({ownerId}:{ownerId:string}) {
  const client=useQueryClient();
  const queryKey=["crm-role-admin",ownerId];
  const query=useQuery({queryKey,queryFn:getRoleAdmin,retry:false,staleTime:0,refetchOnWindowFocus:false,refetchOnReconnect:false});
  const [selected,setSelected]=useState("");
  const [name,setName]=useState("");
  const [busy,setBusy]=useState(false);
  const [reload,setReload]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const running=useRef(false);
  const snapshot=query.data;
  const role=snapshot?.roles.find(r=>r.slug===selected);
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
  return <div className="space-y-5">
    <PageHeader title="Роли и разрешения"/>
    <p className="text-sm text-muted-foreground">Настройки действуют только для новой модели заявок. Системные роли защищены. Новые роли не получают прав автоматически.</p>
    {error&&<p role="alert" className="rounded-md border border-destructive/50 p-3 text-sm text-destructive">{error}</p>}
    {notice&&<p role="status" className="rounded-md border bg-muted p-3 text-sm">{notice}</p>}
    {reload&&<div role="alert" className="flex flex-wrap items-center gap-2 rounded-md border p-3 text-sm"><span>Перед повторной записью загрузите актуальные настройки.</span><Button disabled={busy} variant="outline" onClick={()=>void refresh()}>Обновить</Button></div>}
    <section className="space-y-3 rounded-lg border bg-card p-4">
      <h2 className="font-semibold">Пользовательские роли</h2>
      <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();if(disabled||name.trim().length<2)return;
        void mutate(async()=>{const v=await createProcessRole(name.trim(),snapshot.configuration_revision);setSelected(v.role.slug);setName("");},"Роль создана.");
      }}>
        <label className="min-w-52 flex-1 text-sm">Название новой роли<Input className="mt-1" value={name} onChange={e=>setName(e.target.value)} maxLength={80} disabled={disabled}/></label>
        <Button type="submit" disabled={disabled||name.trim().length<2}>Создать роль</Button>
      </form>
      <label className="block text-sm">Настраиваемая роль
        <select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected} disabled={disabled} onChange={e=>{setSelected(e.target.value);setNotice("");}}>
          <option value="">Выберите роль</option>
          {snapshot.roles.map(r=><option key={r.slug} value={r.slug}>{r.name}{r.active?"":" (отключена)"}</option>)}
        </select>
      </label>
    </section>
    {role&&<RoleEditor key={role.slug+":"+snapshot.configuration_revision} role={role} snapshot={snapshot} disabled={disabled}
      onRename={value=>void mutate(()=>renameRole(role.slug,value,snapshot.configuration_revision),"Название сохранено.")}
      onSave={grant=>void mutate(()=>saveRoleGrant(role.slug,grant,snapshot.configuration_revision),"Разрешение сохранено.")}/>}
  </div>;
}
function RoleEditor({role,snapshot,disabled,onRename,onSave}:{role:AdminRole;snapshot:RoleAdminSnapshot;disabled:boolean;onRename:(name:string)=>void;onSave:(grant:Grant)=>void}) {
  const [name,setName]=useState(role.name);
  const [operation,setOperation]=useState(snapshot.operations[0]?.key??"");
  const op=snapshot.operations.find(o=>o.key===operation);
  const [search,setSearch]=useState("");
  const [filter,setFilter]=useState<"all"|"granted"|"denied">("all");
  const groups=roleOperationGroups(snapshot,role,search,filter);
  const warnings=roleConfigurationWarnings(role,snapshot);
  return <section className="space-y-4 rounded-lg border bg-card p-4">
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
    {groups.map(group=><section key={group.group} className="space-y-2"><h3 className="text-sm font-medium">{group.group}</h3>
      <div className="grid gap-2 sm:grid-cols-2">{group.operations.map(o=>{
       const grant=configuredGrant(role,o.key);
       return <Button key={o.key} type="button" className="h-auto min-h-14 flex-col items-start justify-start whitespace-normal text-left" variant={operation===o.key?"default":"outline"} disabled={disabled} onClick={()=>setOperation(o.key)}>
        <span>{o.label}</span><span className="text-xs opacity-80">{configuredGrantSummary(grant,snapshot.processes)}</span>
       </Button>;
      })}</div>
    </section>)}
    {warnings.length>0&&<section className="space-y-1 rounded-md border p-3 text-sm"><h3 className="font-medium">Предупреждения конфигурации</h3>{warnings.map(w=><p key={w} className="text-muted-foreground">{w}</p>)}</section>}
    {op&&<GrantEditor key={op.key} operation={op} original={configuredGrant(role,op.key)}
      snapshot={snapshot} disabled={disabled} onSave={onSave}/>}
    <p className="text-sm text-muted-foreground">Остальные операции появятся после подключения соответствующих серверных функций. Для перехода также необходимо разрешение конкретного перехода в конструкторе.</p>
  </section>;
}
function GrantEditor({operation,original,snapshot,disabled,onSave}:{operation:AdminOperation;original:Grant;snapshot:RoleAdminSnapshot;disabled:boolean;onSave:(g:Grant)=>void}) {
  const [grant,setGrant]=useState(original);
  const problem=grantProblem(grant,operation,snapshot.processes);
  const changed=JSON.stringify(grant)!==JSON.stringify(original);
  return <div className="space-y-3 rounded-md border bg-background p-4">
    <h3 className="font-medium">{operation.label}</h3>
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
