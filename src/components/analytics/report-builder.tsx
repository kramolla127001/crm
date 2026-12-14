import {requestAccessRefresh,analyticsResultRefresh} from "@/lib/request-access-refresh";
import {useEffect,useRef,useState} from "react";
import type {ExportSource,ExportFormat} from "@/lib/analytics-export";
import {exportFreshReport} from "@/lib/analytics-export-session";
import {Link} from "@tanstack/react-router";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {ErrorState,LoadingState} from "@/components/common";
import {analyticsMonth,analyticsPeriodProblem,formatFlowDuration} from "@/lib/api/canonical-analytics";
import {formatSystemTime} from "@/lib/api/system-settings";
import {drilldownBucket,runDrilldown,type DrilldownBucket,type DrilldownPage,archiveReport,defaultReport,listReportProcesses,listReports,metricLabels,moveReportMetric,reportConfigProblem,reportMetrics,reportNameProblem,reportPeriods,runReport,saveReport,switchReportMode,type ReportPeriod,type ReportConfig,type ReportMetric,type ReportResult,type SavedReport} from "@/lib/api/analytics-reports";

export function ReportBuilder({userId,timezone}:{userId:string;timezone:string}){
 const client=useQueryClient();
 const listKey=["crm-personal-reports",userId];
 const reports=useQuery({queryKey:listKey,queryFn:listReports,...requestAccessRefresh});
 const [cursorStack,setCursorStack]=useState<(string|null)[]>([null]);
 const after=cursorStack.at(-1)??null;
 const processes=useQuery({queryKey:["crm-report-processes",userId,after],queryFn:()=>listReportProcesses(after),...requestAccessRefresh});
 const [draft,setDraft]=useState(()=>defaultReport(timezone));
 const [selected,setSelected]=useState<SavedReport|null>(null);
 const [name,setName]=useState("");
 const [applied,setApplied]=useState<ReportConfig|null>(null);
 const [busy,setBusy]=useState(false),[uncertain,setUncertain]=useState(false),[message,setMessage]=useState("");
 const running=useRef(false);
 const query=useQuery({queryKey:["crm-report-run",userId,timezone,applied],queryFn:()=>runReport(applied!),enabled:applied!==null,...analyticsResultRefresh});
 const problem=reportConfigProblem(draft),nameProblem=reportNameProblem(name);
 const locked=busy||uncertain||reports.isFetching||reports.isError||reports.isPending;
 const stale=selected!==null&&!reports.data?.items.some(r=>r.id===selected.id&&r.revision===selected.revision);
 function change(next:ReportConfig){setDraft(next);setApplied(null);}
 function choose(report:SavedReport|null){setSelected(report);setName(report?.name??"");change(report?{...report.config,metrics:[...report.config.metrics]}:defaultReport(timezone));setMessage("");}
 async function reload(){
  if(running.current)return;
  running.current=true;setBusy(true);
  try{const result=await reports.refetch();if(result.isError)throw result.error;choose(null);setUncertain(false);}
  catch(e){setMessage(e instanceof Error?e.message:"Не удалось обновить отчёты.");setUncertain(true);}
  finally{running.current=false;setBusy(false);}
 }
 async function mutate(action:"save"|"archive"|"restore"){
  if(locked||stale||running.current||(action==="save"&&(problem||nameProblem||selected?.archived))||(action!=="save"&&!selected))return;
  if(action==="archive"&&!window.confirm("Архивировать этот личный отчёт? Заявки и данные аналитики не изменятся."))return;
  running.current=true;setBusy(true);setMessage("");
  try{
   const next=action==="save"?await saveReport(name,draft,selected):await archiveReport(selected!,action==="archive");
   await client.cancelQueries({queryKey:listKey});
   client.setQueryData<{items:SavedReport[]}>(listKey,old=>({items:[...(old?.items??[]).filter(r=>r.id!==next.id),next]}));
   choose(next);
   const result=await reports.refetch();
   if(result.isError)throw result.error;
   setMessage(action==="save"?"Отчёт сохранён.":action==="archive"?"Отчёт архивирован.":"Отчёт восстановлен.");
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось изменить отчёт.");}
  finally{running.current=false;setBusy(false);}
 }
 function calculate(){if(problem||stale||reports.isError||reports.isPending||reports.isFetching||busy||query.isFetching)return;if(applied&&JSON.stringify(applied)===JSON.stringify(draft))void query.refetch();else setApplied({...draft,metrics:[...draft.metrics]});}
 const processItems=processes.isError||processes.isFetching?[]:processes.data?.items??[];
 // A failed authorization refresh must not keep rendering previously cached definitions/results.
 if(reports.isError)return <ErrorState error={reports.error} onRetry={()=>void reload()}/>;
 return <div className="space-y-4">
  <section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">Личные отчёты</h2>
   <p className="text-sm text-muted-foreground">До 50 активных и 100 шаблонов всего, включая архив. Сохраняются параметры, не результаты. Права проверяются при каждом расчёте.</p>
   {reports.isPending?<LoadingState/>:null}
   <label className="block text-sm">Сохранённый отчёт<select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected?.id??""} disabled={locked} onChange={e=>choose(reports.data?.items.find(r=>r.id===e.target.value)??null)}><option value="">Новый отчёт</option>{[...(reports.data?.items??[])].sort((a,b)=>Number(a.archived)-Number(b.archived)||a.name.localeCompare(b.name)).map(r=><option key={r.id} value={r.id}>{r.name}{r.archived?" (архив)":""}</option>)}</select></label>
   <label className="block text-sm">Название отчёта<Input value={name} disabled={busy||selected?.archived===true} maxLength={120} onChange={e=>setName(e.target.value)}/></label>
   {stale&&<p role="alert">Отчёт изменился. Обновите список перед сохранением.</p>}
   {message&&<p role={uncertain?"alert":"status"} className="text-sm">{message}</p>}
   <div className="flex flex-wrap gap-2">
    <Button type="button" disabled={locked||stale||!!problem||!!nameProblem||selected?.archived===true} onClick={()=>void mutate("save")}>Сохранить отчёт</Button>
    {selected&&<Button type="button" variant="outline" disabled={locked||stale} onClick={()=>void mutate(selected.archived?"restore":"archive")}>{selected.archived?"Восстановить":"Архивировать"}</Button>}
    <Button type="button" variant="outline" disabled={busy||uncertain} onClick={()=>choose(null)}>Новый отчёт</Button>
    {(uncertain||stale)&&<Button type="button" variant="outline" disabled={busy} onClick={()=>void reload()}>Обновить список</Button>}
   </div>
  </section>
  <section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">Параметры расчёта</h2>
   <fieldset disabled={busy||selected?.archived===true} className="space-y-3">
    <label className="block text-sm">Тип отчёта<select className="mt-1 block w-full rounded-md border bg-background p-2" value={draft.mode} onChange={e=>change(switchReportMode(draft,e.target.value==="flow"?"flow":"cohort"))}><option value="cohort">Когорта создания</option><option value="flow">История переходов и SLA</option></select></label>
    <p className="text-sm text-muted-foreground">{draft.mode==="cohort"?"Период создания; состояние на момент расчёта.":"Период закрытия посещений и входа на конечные этапы; рабочее и календарное время раздельно."}</p>
    <label className="block text-sm">Режим периода<select className="mt-1 block w-full rounded-md border bg-background p-2" value={draft.period??"fixed"} onChange={e=>{const period=e.target.value as ReportPeriod;change({...draft,...(period!=="fixed"&&analyticsPeriodProblem(draft.from,draft.until)?analyticsMonth(timezone):{}),period});}}>{Object.entries(reportPeriods).map(([key,label])=><option key={key} value={key}>{label}</option>)}</select></label>
    {(!draft.period||draft.period==="fixed")?<div className="flex flex-wrap gap-3"><label className="text-sm">С даты<Input type="date" value={draft.from} onChange={e=>change({...draft,from:e.target.value})}/></label><label className="text-sm">До даты (не включая)<Input type="date" value={draft.until} onChange={e=>change({...draft,until:e.target.value})}/></label></div>:<p className="text-sm text-muted-foreground">Границы определяются сервером при каждом расчёте по часовому поясу системы. Результат показывает фактические даты.</p>}
    <label className="block text-sm">Доска<select className="mt-1 block w-full rounded-md border bg-background p-2" value={draft.process_id??""} disabled={processes.isFetching} onChange={e=>change({...draft,process_id:e.target.value||null})}><option value="">Все доступные доски</option>{draft.process_id&&!processItems.some(p=>p.id===draft.process_id)&&<option value={draft.process_id}>Сохранённый фильтр (вне текущей страницы или области доступа)</option>}{processItems.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}</select></label>
    <div className="flex flex-wrap items-center gap-2"><Button type="button" variant="outline" size="sm" disabled={processes.isFetching||cursorStack.length===1} onClick={()=>setCursorStack(s=>s.slice(0,-1))}>Предыдущие доски</Button><Button type="button" variant="outline" size="sm" disabled={processes.isFetching||processes.isError||!processes.data?.next_after} onClick={()=>{const next=processes.data?.next_after;if(next)setCursorStack(s=>[...s,next]);}}>Следующие доски</Button></div>
    {processes.isError&&<ErrorState error={processes.error} onRetry={()=>processes.refetch()}/>}
    <h3 className="font-medium">Показатели и порядок</h3>
    {draft.mode==="cohort"&&<p className="text-sm text-muted-foreground">Разрезы по доскам, подразделениям и командам используют текущую принадлежность созданных за период заявок. Пустая принадлежность выделяется отдельно. До 200 групп на разрез.</p>}
    {reportMetrics[draft.mode].map(k=><label key={k} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.metrics.includes(k)} onChange={e=>change({...draft,metrics:e.target.checked?[...draft.metrics,k]:draft.metrics.filter(m=>m!==k)})}/>{metricLabels[k]}</label>)}
    <div className="space-y-1">{draft.metrics.map((k,i)=><div key={k} className="flex items-center gap-2 rounded-md border p-2 text-sm"><span className="flex-1">{i+1}. {metricLabels[k]}</span><Button type="button" variant="outline" size="sm" aria-label={"Выше: "+metricLabels[k]} disabled={i===0} onClick={()=>change(moveReportMetric(draft,k,-1))}>↑</Button><Button type="button" variant="outline" size="sm" aria-label={"Ниже: "+metricLabels[k]} disabled={i===draft.metrics.length-1} onClick={()=>change(moveReportMetric(draft,k,1))}>↓</Button></div>)}</div>
   </fieldset>
   {problem&&<p role="alert" className="text-sm text-destructive">{problem}</p>}
   <Button type="button" disabled={!!problem||busy||stale||reports.isError||reports.isPending||reports.isFetching||selected?.archived===true||query.isFetching} onClick={calculate}>Рассчитать отчёт</Button>
  </section>
  {applied&&!stale&&!reports.isFetching&&(query.isError?<ErrorState error={query.error} onRetry={()=>query.refetch()}/>:query.isFetching||!query.data?<LoadingState/>:<ReportResults key={query.data.as_of+JSON.stringify(applied)} config={applied} data={query.data} drilldownUserId={userId} exportLoad={async()=>({config:applied,result:await runReport(applied)})}/>)}
 </div>;
}
const headers:Record<string,string>={group_name:"Группа",department_name:"Подразделение команды",created:"Создано",open_now:"Незавершённые сейчас",terminal_now:"На конечных этапах сейчас",day:"Дата",count:"Количество",process_name:"Доска",configuration_from:"Правила с",stage_name:"Колонка",terminal:"Конечный",time_mode:"Модель времени",terminals:"Завершения",lead_measured:"Lead измерено",cycle_measured:"Cycle измерено",lead_mean_seconds:"Lead среднее",lead_median_seconds:"Lead медиана",cycle_mean_seconds:"Cycle среднее",cycle_median_seconds:"Cycle медиана",visits:"Посещения",measured_visits:"Измерено",total_seconds:"Сумма",mean_seconds:"Среднее",median_seconds:"Медиана",measured:"SLA измерено",breached:"SLA превышено"};
const columns:Partial<Record<ReportMetric,string[]>>={by_process:["group_name","created","open_now","terminal_now"],by_department:["group_name","created","open_now","terminal_now"],by_team:["group_name","department_name","created","open_now","terminal_now"],created_by_day:["day","count"],stage_distribution:["process_name","configuration_from","stage_name","terminal","count"],duration_by_mode:["time_mode","terminals","lead_measured","lead_mean_seconds","lead_median_seconds","cycle_measured","cycle_mean_seconds","cycle_median_seconds"],stage_visits:["process_name","configuration_from","stage_name","time_mode","visits","measured_visits","total_seconds","mean_seconds","median_seconds"],process_sla:["time_mode","measured","breached"],stage_sla:["process_name","configuration_from","stage_name","time_mode","measured","breached"]};
function display(k:string,value:string|number|boolean|null|undefined):string{
 if(k.endsWith("_seconds"))return formatFlowDuration(value==null?null:String(value));
 if(k==="time_mode")return value==="working"?"Рабочее время":value==="calendar"?"Календарное время":"—";
 return value==null?"—":typeof value==="boolean"?(value?"Да":"Нет"):String(value);
}
const outcomeLabels:Record<string,string>={success:"Успех",failure:"Неуспех",cancelled:"Отмена",other:"Другой результат",unclassified:"Не классифицировано"};
type DrilldownSource={key:readonly unknown[];load:(metric:ReportMetric,bucket:DrilldownBucket,after:string|null)=>Promise<DrilldownPage>};
export function ReportResults({config,data,drilldownUserId,drilldownSource,exportLoad}:{config:ReportConfig;data:ReportResult;drilldownUserId?:string;drilldownSource?:DrilldownSource;exportLoad?:()=>Promise<ExportSource>}){
 const [selection,setSelection]=useState<{metric:ReportMetric;bucket:DrilldownBucket;label:string}|null>(null);
 function cell(metric:ReportMetric,column:string,value:string,row?:Record<string,string|number|boolean|null>){
  const bucket=drilldownBucket(metric,column,row);
  return drilldownUserId&&bucket!==null&&value!=="0"&&value!=="—"?<Button type="button" variant="link" className="h-auto p-0 tabular-nums" aria-label={"Детализация: "+metricLabels[metric]+" · "+value} onClick={()=>setSelection({metric,bucket,label:metricLabels[metric]+" · "+value})}>{value}</Button>:value;
 }
 return <section className="space-y-4">
  <h2 className="font-semibold">Результаты отчёта</h2>
  {exportLoad&&drilldownUserId&&<ReportExport userId={drilldownUserId} load={exportLoad}/>}
  <p className="text-sm text-muted-foreground">{data.from} — {data.until} (не включая), {data.timezone}. Рассчитано: {formatSystemTime(data.as_of,data.timezone)}.</p>
  {data.excluded_incomplete_requests!=="0"&&<p role="status">Исключено заявок с неполной историей: {data.excluded_incomplete_requests}.</p>}
  {config.metrics.map(k=>{const value=data.metrics[k];const cols=columns[k]??[];
   return <div key={k} className="space-y-2 rounded-md border bg-card p-3"><h3 className="font-medium">{metricLabels[k]}</h3>
    {typeof value==="string"?<p className="text-2xl tabular-nums">{cell(k,k,value)}</p>:Array.isArray(value)?value.length?<div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr>{cols.map(c=><th key={c} scope="col" className="p-2">{headers[c]}</th>)}</tr></thead><tbody>{value.map((r,i)=><tr key={i} className="border-t">{cols.map(c=><td key={c} className="p-2 tabular-nums">{c==="group_name"&&r[c]==null?(r["group_id"]==null?"Не указано":"Недоступное название"):cell(k,c,c==="configuration_from"&&typeof r[c]==="string"?formatSystemTime(String(r[c]),data.timezone):display(c,r[c]),r)}</td>)}</tr>)}</tbody></table></div>:<p className="text-sm text-muted-foreground">Нет доступных данных.</p>:value&&k==="outcomes"?<div className="grid gap-2 sm:grid-cols-2">{Object.entries(outcomeLabels).map(([key,label])=><div key={key} className="flex justify-between gap-2"><span>{label}</span><span className="tabular-nums">{cell(k,key,value[key]??"—")}</span></div>)}</div>:<p>Показатель недоступен.</p>}
   </div>;})}
  {selection&&drilldownUserId&&<DrilldownPanel key={JSON.stringify(selection)} userId={drilldownUserId} config={config} data={data} {...(drilldownSource?{source:drilldownSource}:{})} selection={selection} onClose={()=>setSelection(null)}/>}
 </section>;
}
function DrilldownPanel({userId,config,data,source,selection,onClose}:{userId:string;config:ReportConfig;data:ReportResult;source?:DrilldownSource;selection:{metric:ReportMetric;bucket:DrilldownBucket;label:string};onClose:()=>void}){
 const [cursors,setCursors]=useState<(string|null)[]>([null]),after=cursors.at(-1)??null;
 const sla=selection.metric==="process_sla"||selection.metric==="stage_sla";
 const duration=selection.metric==="duration_by_mode";
 const actualLabel=selection.metric==="process_sla"?"Lead Time":selection.metric==="stage_sla"?"Длительность посещения":duration?(selection.bucket["count"]==="cycle_measured"?"Cycle Time":"Lead Time"):"Длительность посещения";
 const page=useQuery({queryKey:["crm-report-drilldown",userId,source?["library",...source.key]:["personal",config],data.from,data.until,data.timezone,data.as_of,selection.metric,selection.bucket,after],queryFn:()=>source?source.load(selection.metric,selection.bucket,after):runDrilldown(config,data,selection.metric,selection.bucket,after),...analyticsResultRefresh});
 return <section className="space-y-3 rounded-lg border bg-card p-4"><div className="flex items-center justify-between gap-2"><h3 className="font-semibold">Детализация: {selection.label}</h3><Button type="button" variant="outline" onClick={onClose}>Закрыть</Button></div>
 <p className="text-sm text-muted-foreground">{config.mode==="flow"?"Каждая строка — отдельный переход; одна заявка может встречаться несколько раз. Требуются разрешения аналитики, карточки и истории. ":"Только заявки, доступные одновременно по аналитике и просмотру карточек. "}Состояние актуально на момент детализации, поэтому список может отличаться от агрегата. Период зафиксирован по результату отчёта. {source&&"Для общего шаблона повторно проверяются аудитория, версия и фильтры. При изменении периода пересчитайте блок."}</p>
 {page.isError?<ErrorState error={page.error} onRetry={()=>page.refetch()}/>:page.isFetching||!page.data?<LoadingState/>:page.data.items.length?<table className="w-full text-sm"><thead><tr><th className="text-left">Номер заявки</th>{config.mode==="flow"?<><th className="text-left">Из этапа</th><th className="text-left">В этап</th><th className="text-left">Переход</th><th className="text-left">{actualLabel}</th>{sla&&<><th className="text-left">Норматив</th><th className="text-left">Превышение</th><th className="text-left">SLA</th></>}</>:<th className="text-left">Создана</th>}</tr></thead><tbody>{page.data.items.map(r=><tr key={r.event_id??r.id} className="border-t"><td><Link to="/requests" search={{request:r.id}} preload={false} className="font-medium text-primary underline-offset-4 hover:underline" aria-label={"Открыть заявку № "+r.number}>{r.number}</Link></td>{config.mode==="flow"?<><td>{r.stage_name??"—"}</td><td>{r.to_stage_name??"—"}</td><td>{r.departed?formatSystemTime(r.departed,data.timezone):"—"}</td><td>{sla||duration?(r.actual_seconds==null?"—":r.actual_seconds+" с"):display("seconds_seconds",r.seconds)} · {display("time_mode",r.time_mode)}</td>{sla&&<><td>{r.target_seconds==null?"—":r.target_seconds+" с"}</td><td>{r.overrun_seconds==null?"—":r.overrun_seconds+" с"}</td><td>{r.sla_breached===true?"Нарушен":r.sla_breached===false?"Соблюдён":"—"}</td></>}</>:<td>{formatSystemTime(r.created_at,data.timezone)}</td>}</tr>)}</tbody></table>:<p>Нет доступных для просмотра заявок.</p>}
 <div className="flex flex-wrap gap-2"><Button type="button" variant="outline" disabled={page.isFetching||cursors.length===1} onClick={()=>setCursors(c=>c.slice(0,-1))}>Назад</Button><Button type="button" variant="outline" disabled={page.isFetching||page.isError||!page.data?.next_after} onClick={()=>{const next=page.data?.next_after;if(next)setCursors(c=>[...c,next]);}}>Далее</Button></div></section>;
}

function ReportExport({userId,load}:{userId:string;load:()=>Promise<ExportSource>}){
 const [busy,setBusy]=useState(false),[error,setError]=useState("");
 const running=useRef(false),mounted=useRef(false);
 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false;};},[]);
 async function save(format:ExportFormat){
  if(running.current)return;running.current=true;setBusy(true);setError("");
  try{await exportFreshReport(userId,load,format,()=>mounted.current);}
  catch(e){if(mounted.current)setError(e instanceof Error?e.message:"Не удалось экспортировать отчёт.");}
  finally{running.current=false;if(mounted.current)setBusy(false);}
 }
 return <div className="space-y-2"><div className="flex flex-wrap gap-2"><Button type="button" variant="outline" size="sm" disabled={busy} onClick={()=>void save("csv")}>Экспорт CSV</Button><Button type="button" variant="outline" size="sm" disabled={busy} onClick={()=>void save("xlsx")}>Экспорт XLSX</Button></div>
 <p className="text-xs text-muted-foreground">Экспорт заново рассчитывает выбранный отчёт по текущим правам. Только агрегаты; в XLSX значения сохранены как текст без округления. CSV импортируйте с текстовым типом столбцов.</p>
 {busy&&<p role="status">Расчёт выгрузки…</p>}{error&&<p role="alert" className="text-sm text-destructive">{error}</p>}</div>;
}
