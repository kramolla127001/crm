import {useRef,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {LoadingState,ErrorState} from "@/components/common";
import {ReportResults} from "./report-builder";
import {defaultReport,listReports,reportNameProblem,reportPeriodLabel,metricLabels,type ReportConfig} from "@/lib/api/analytics-reports";
import {archiveLibraryItem,audienceGroups,audienceProblem,changeAudienceMode,copyLibraryDefinition,copyReportConfig,definitionProblem,getAudienceOptions,isDashboard,listAnalyticsLibrary,moveDashboardTile,personalAudience,runLibraryItem,saveLibraryItem,type AnalyticsAudience,type AudienceMode,type DashboardTile,type LibraryDefinition,type LibraryItem,type LibraryKind} from "@/lib/api/analytics-library";

export function AnalyticsLibrary({userId,timezone}:{userId:string;timezone:string}){
 const [cursors,setCursors]=useState<(string|null)[]>([null]),after=cursors.at(-1)??null;
 const page=useQuery({queryKey:["crm-analytics-library",userId,after],queryFn:()=>listAnalyticsLibrary(after),retry:false,staleTime:0,gcTime:0});
 const templates=useQuery({queryKey:["crm-personal-reports",userId],queryFn:listReports,retry:false,staleTime:0,gcTime:0});
 const [selected,setSelected]=useState<LibraryItem|null>(null);
 const [kind,setKind]=useState<LibraryKind>("dashboard"),[name,setName]=useState("");
 const [definition,setDefinition]=useState<LibraryDefinition>({version:1,tiles:[]});
 const [audience,setAudience]=useState<AnalyticsAudience>(personalAudience);
 const [templateId,setTemplateId]=useState("");
 const [busy,setBusy]=useState(false),[uncertain,setUncertain]=useState(false),[message,setMessage]=useState("");
 const running=useRef(false);
 const canPublish=kind==="report"?page.data?.can_publish_reports===true:page.data?.can_publish_dashboards===true;
 const options=useQuery({queryKey:["crm-analytics-audience",userId,kind],queryFn:()=>getAudienceOptions(kind),enabled:canPublish&&audience.mode==="selected"&&(!selected||selected.owned),retry:false,staleTime:0,gcTime:0});
 const audienceOptions=canPublish&&!options.isError?options.data:undefined;
 const stale=selected!==null&&!page.data?.items.some(r=>r.id===selected.id&&r.revision===selected.revision);
 const canEdit=!selected||selected.owned&&!selected.archived;
 const locked=busy||uncertain||stale||page.isFetching||page.isError||page.isPending;
 const problem=definitionProblem(kind,definition)||audienceProblem(audience)||reportNameProblem(name);
 const selectedTemplate=!templates.isError?templates.data?.items.find(r=>r.id===templateId&&!r.archived):undefined;
 function reset(nextKind:LibraryKind="dashboard"){
  setSelected(null);setKind(nextKind);setName("");setAudience(personalAudience());
  setDefinition(nextKind==="report"?defaultReport(timezone):{version:1,tiles:[]});setTemplateId("");
 }
 function choose(item:LibraryItem){setSelected(item);setKind(item.kind);setName(item.name);setDefinition(copyLibraryDefinition(item.definition));setAudience(item.audience??personalAudience());setTemplateId("");setMessage("");}
 async function reload(){
  if(running.current)return;running.current=true;setBusy(true);
  try{const r=await page.refetch();if(r.isError)throw r.error;reset();setUncertain(false);setMessage("");}
  catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось обновить библиотеку.");}
  finally{running.current=false;setBusy(false);}
 }
 async function mutate(action:"save"|"archive"|"restore"){
  if(locked||running.current||(action==="save"&&(!canEdit||problem||(audience.mode!=="personal"&&!canPublish)))||(action!=="save"&&!selected?.owned))return;
  if((action==="save"&&audience.mode!=="personal"||action==="restore"&&selected?.shared)&&!window.confirm("Опубликовать название и параметры шаблона для выбранной аудитории? Данные будут рассчитаны по правам получателя. Не включайте конфиденциальную информацию в названия."))return;
  if(action==="archive"&&!window.confirm("Архивировать шаблон и прекратить его распространение?"))return;
  running.current=true;setBusy(true);setMessage("");
  try{
   await (action==="save"?saveLibraryItem(kind,name,definition,audience,selected):archiveLibraryItem(selected!,action==="archive"));
   const result=await page.refetch();if(result.isError)throw result.error;reset();
   setMessage(action==="save"?"Шаблон сохранён.":action==="archive"?"Шаблон архивирован.":"Шаблон восстановлен.");
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось изменить шаблон.");}
  finally{running.current=false;setBusy(false);}
 }
 function addTemplate(){
  if(!selectedTemplate||!canEdit||locked)return;
  const config=copyReportConfig(selectedTemplate.config);
  if(kind==="report"){setDefinition(config);if(!name)setName(selectedTemplate.name);return;}
  if(isDashboard(definition)&&definition.tiles.length<6)setDefinition({...definition,tiles:[...definition.tiles,{id:crypto.randomUUID(),title:selectedTemplate.name,width:"half",config}]});
 }
 function updateTile(id:string,patch:Partial<DashboardTile>){if(isDashboard(definition))setDefinition({...definition,tiles:definition.tiles.map(t=>t.id===id?{...t,...patch}:t)});}
 if(page.isError)return <ErrorState error={page.error} onRetry={()=>void reload()}/>;
 if(!page.data)return <LoadingState/>;
 return <div className="space-y-4">
  <section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">Библиотека отчётов и дашбордов</h2>
   <p className="text-sm text-muted-foreground">Личные и общие шаблоны. Публикация не передаёт права автора. При каждом расчёте проверяется текущая аудитория и собственные права аналитики получателя.</p>
   <div className="flex flex-wrap gap-2"><Button variant="outline" type="button" disabled={busy||uncertain} onClick={()=>reset("report")}>Новый шаблон отчёта</Button><Button variant="outline" type="button" disabled={busy||uncertain} onClick={()=>reset("dashboard")}>Новый дашборд</Button></div>
   <label className="block text-sm">Шаблон<select value={selected?.id??""} disabled={busy||uncertain||page.isFetching} className="mt-1 block w-full rounded-md border bg-background p-2" onChange={e=>{const item=page.data?.items.find(i=>i.id===e.target.value);if(item)choose(item);else reset();}}><option value="">Новый шаблон</option>{page.data.items.map(i=><option key={i.id} value={i.id}>{i.kind==="dashboard"?"Дашборд":"Отчёт"} · {i.name} · {i.owned?"мой":"общий"}{i.archived?" (архив)":""}</option>)}</select></label>
   <div className="flex flex-wrap gap-2"><Button size="sm" variant="outline" type="button" disabled={busy||uncertain||page.isFetching||cursors.length===1} onClick={()=>{reset();setCursors(c=>c.slice(0,-1));}}>Предыдущая страница</Button><Button size="sm" variant="outline" type="button" disabled={busy||uncertain||page.isFetching||!page.data.next_after} onClick={()=>{const next=page.data?.next_after;if(next){reset();setCursors(c=>[...c,next]);}}}>Следующая страница</Button></div>
   {stale&&<p role="alert">Шаблон изменился или больше не доступен. Обновите список.</p>}
   {message&&<p role={uncertain?"alert":"status"}>{message}</p>}
   {(uncertain||stale)&&<Button variant="outline" type="button" disabled={busy} onClick={()=>void reload()}>Обновить список</Button>}
  </section>
  {!stale&&canEdit&&<section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">{kind==="dashboard"?"Настройка дашборда":"Публикация шаблона отчёта"}</h2>
   <fieldset disabled={locked} className="space-y-3">
    <label className="block text-sm">Название<Input value={name} maxLength={120} onChange={e=>setName(e.target.value)}/></label>
    <p className="text-sm text-muted-foreground">Блоки копируют конфигурацию сохранённых личных отчётов, а не их результаты. Последующее редактирование исходного отчёта не изменяет опубликованный шаблон.</p>
    {templates.isError?<ErrorState error={templates.error} onRetry={()=>templates.refetch()}/>:<div className="flex flex-wrap items-end gap-2"><label className="flex-1 text-sm">Личный отчёт<select className="mt-1 block w-full rounded-md border bg-background p-2" value={templateId} onChange={e=>setTemplateId(e.target.value)}><option value="">Выберите отчёт</option>{templates.data?.items.filter(r=>!r.archived).map(r=><option key={r.id} value={r.id}>{r.name}</option>)}</select></label><Button type="button" variant="outline" disabled={!selectedTemplate||(isDashboard(definition)&&definition.tiles.length>=6)} onClick={addTemplate}>{kind==="report"?"Копировать параметры":"Добавить блок"}</Button></div>}
    {isDashboard(definition)?<div className="space-y-2">{definition.tiles.map((t,i)=><div key={t.id} className="space-y-2 rounded-md border p-3"><label className="block text-sm">Название блока<Input value={t.title} maxLength={120} onChange={e=>updateTile(t.id,{title:e.target.value})}/></label><label className="text-sm">Ширина<select value={t.width} onChange={e=>updateTile(t.id,{width:e.target.value==="full"?"full":"half"})} className="ml-2 rounded border bg-background p-1"><option value="half">Половина</option><option value="full">Полная</option></select></label><p className="text-xs text-muted-foreground">{reportPeriodLabel(t.config)} · {t.config.metrics.map(m=>metricLabels[m]).join(", ")}</p><div className="flex gap-2"><Button type="button" size="sm" variant="outline" disabled={i===0} onClick={()=>setDefinition(moveDashboardTile(definition,t.id,-1))}>Выше</Button><Button type="button" size="sm" variant="outline" disabled={i===definition.tiles.length-1} onClick={()=>setDefinition(moveDashboardTile(definition,t.id,1))}>Ниже</Button><Button type="button" size="sm" variant="outline" onClick={()=>setDefinition({...definition,tiles:definition.tiles.filter(x=>x.id!==t.id)})}>Удалить</Button></div></div>)}</div>:<p className="text-sm">{reportPeriodLabel(definition)} · {definition.metrics.map(m=>metricLabels[m]).join(", ")}</p>}
    <h3 className="font-medium">Аудитория</h3>
    <label className="block text-sm">Доступ<select className="mt-1 block w-full rounded-md border bg-background p-2" value={audience.mode} onChange={e=>setAudience(a=>changeAudienceMode(a,e.target.value as AudienceMode))}><option value="personal">Только я</option><option value="all" disabled={!canPublish}>Все с правом аналитики</option><option value="selected" disabled={!canPublish}>Выбранные роли, команды, подразделения</option></select></label>
    {!canPublish&&<p className="text-sm text-muted-foreground">Нет разрешения на публикацию этого типа шаблона. Можно сохранить личный шаблон или прекратить публикацию своего шаблона.</p>}
    {audience.mode==="selected"&&<div className="space-y-3">{options.isError?<ErrorState error={options.error} onRetry={()=>options.refetch()}/>:null}{audienceGroups.map(k=><fieldset key={k} className="rounded border p-2"><legend className="text-sm">{({roles:"Роли",teams:"Команды",departments:"Подразделения"})[k]}</legend>{[...(audienceOptions?.[k]??[]),...audience[k].filter(id=>!audienceOptions?.[k].some(o=>o.id===id)).map(id=>({id,name:"Недоступный элемент"}))].map(o=><label key={o.id} className="flex gap-2 text-sm"><input type="checkbox" checked={audience[k].includes(o.id)} disabled={!canPublish&&!audience[k].includes(o.id)} onChange={e=>setAudience(a=>({...a,[k]:e.target.checked?[...a[k],o.id]:a[k].filter(id=>id!==o.id)}))}/>{o.name}</label>)}</fieldset>)}</div>}
   </fieldset>
   {problem&&<p role="status" className="text-sm text-muted-foreground">{problem}</p>}
   <Button type="button" disabled={locked||!!problem||(audience.mode!=="personal"&&!canPublish)} onClick={()=>void mutate("save")}>{audience.mode==="personal"?"Сохранить личный шаблон":"Сохранить и опубликовать"}</Button>
  </section>}
  {!stale&&selected?.owned&&<Button type="button" variant="outline" disabled={locked||(selected.archived&&selected.shared&&!canPublish)} onClick={()=>void mutate(selected.archived?"restore":"archive")}>{selected.archived?"Восстановить":"Архивировать"}</Button>}
  {!page.isFetching&&!stale&&selected&&!selected.archived&&<LibraryPreview key={selected.id+":"+selected.revision} item={selected} userId={userId}/>}
 </div>;
}
function LibraryPreview({item,userId}:{item:LibraryItem;userId:string}){
 return <section className="space-y-3"><h2 className="font-semibold">{item.name} · сохранённая версия</h2><p className="text-sm text-muted-foreground">Каждый блок рассчитывается отдельно по вашим правам. Несохранённые изменения не участвуют.</p><div className="grid gap-3 lg:grid-cols-2">{isDashboard(item.definition)?item.definition.tiles.map(t=><div key={t.id} className={t.width==="full"?"lg:col-span-2":""}><LibraryTile item={item} tile={t.id} title={t.title} userId={userId}/></div>):<div className="lg:col-span-2"><LibraryTile item={item} tile={null} title={item.name} userId={userId}/></div>}</div></section>;
}
function LibraryTile({item,tile,title,userId}:{item:LibraryItem;tile:string|null;title:string;userId:string}){
 const [enabled,setEnabled]=useState(false);
 const result=useQuery({queryKey:["crm-analytics-library-run",userId,item.id,item.revision,tile],queryFn:()=>runLibraryItem(item,tile),enabled,retry:false,staleTime:0,gcTime:0,refetchOnWindowFocus:false});
 return <div className="space-y-3 rounded-lg border bg-card p-3"><h3 className="font-medium">{title}</h3><Button type="button" variant="outline" disabled={result.isFetching} onClick={()=>{if(enabled)void result.refetch();else setEnabled(true);}}>Рассчитать блок</Button>{enabled&&(result.isError?<ErrorState error={result.error} onRetry={()=>result.refetch()}/>:result.isFetching||!result.data?<LoadingState/>:<ReportResults config={result.data.config} data={result.data.result}/>)}</div>;
}
