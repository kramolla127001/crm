import {requestAccessRefresh,analyticsResultRefresh} from "@/lib/request-access-refresh";
import {createFileRoute,Link} from "@tanstack/react-router";
import {useState} from "react";
import {ReportBuilder} from "@/components/analytics/report-builder";
import {AnalyticsLibrary} from "@/components/analytics/analytics-library";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {PageHeader,LoadingState,ErrorState} from "@/components/common";
import {useMe} from "@/hooks/use-auth";
import {canViewAnalytics} from "@/lib/permissions";
import {useSystemSettings} from "@/hooks/use-system-settings";
import {formatSystemTime} from "@/lib/api/system-settings";
import {analyticsMonth,analyticsPeriodProblem,getAnalyticsOverview,getAnalyticsFlow,getModuleAvailability,formatFlowDuration,type AnalyticsOverview,type FlowAnalytics} from "@/lib/api/canonical-analytics";

export const Route=createFileRoute("/_app/canonical-analytics")({component:AnalyticsPage});
export function AnalyticsPage(){
 const me=useMe();
 const {timezone}=useSystemSettings();
 return canViewAnalytics(me)?<Workspace key={me.id} userId={me.id} timezone={timezone}/>:<div className="space-y-3"><PageHeader title="Аналитика"/><p role="status">Нет разрешения на просмотр аналитики.</p></div>;
}
function Workspace({userId,timezone}:{userId:string;timezone:string}){
 const availability=useQuery({queryKey:["crm-module-availability",userId],queryFn:getModuleAvailability,...requestAccessRefresh});
 if(availability.isError)return <ErrorState error={availability.error} onRetry={()=>availability.refetch()}/>;
 if(!availability.data)return <LoadingState/>;
 if(!availability.data.canonical_analytics)return <div className="space-y-3"><PageHeader title="Аналитика"/><p role="status">Модуль отключён или доступ к аналитике изменился. Обновите профиль.</p><Button asChild variant="outline"><Link to="/requests">К заявкам</Link></Button></div>;
 return <><div hidden={availability.isFetching}><AnalyticsWorkspace key={timezone} userId={userId} timezone={timezone}/></div>{availability.isFetching&&<LoadingState/>}</>;
}
function AnalyticsWorkspace({userId,timezone}:{userId:string;timezone:string}){
 const [draft,setDraft]=useState(()=>analyticsMonth(timezone)),[period,setPeriod]=useState(()=>analyticsMonth(timezone));
 const [mode,setMode]=useState<"cohort"|"flow"|"report"|"library">("cohort");
 const problem=analyticsPeriodProblem(draft.from,draft.until);
 const result=useQuery({queryKey:["crm-analytics-overview",userId,period.from,period.until,timezone],queryFn:()=>getAnalyticsOverview(period.from,period.until),...analyticsResultRefresh,enabled:mode==="cohort"});
 const flow=useQuery({queryKey:["crm-analytics-flow",userId,period.from,period.until,timezone],queryFn:()=>getAnalyticsFlow(period.from,period.until),...analyticsResultRefresh,enabled:mode==="flow"});
 const active=mode==="cohort"?result:flow;
 return <div className="space-y-5">
  <PageHeader title="Аналитика"/>
  <div className="flex flex-wrap gap-2" role="group" aria-label="Режим аналитики">
   <Button type="button" variant={mode==="cohort"?"default":"outline"} aria-pressed={mode==="cohort"} onClick={()=>setMode("cohort")}>Когорта создания</Button>
   <Button type="button" variant={mode==="flow"?"default":"outline"} aria-pressed={mode==="flow"} onClick={()=>setMode("flow")}>История переходов</Button>
   <Button type="button" variant={mode==="report"?"default":"outline"} aria-pressed={mode==="report"} onClick={()=>setMode("report")}>Конструктор отчётов</Button>
   <Button type="button" variant={mode==="library"?"default":"outline"} aria-pressed={mode==="library"} onClick={()=>setMode("library")}>Библиотека и дашборды</Button>
  </div>
  {mode==="library"?<AnalyticsLibrary userId={userId} timezone={timezone}/>:mode==="report"?<ReportBuilder userId={userId} timezone={timezone}/>:<>
  <p className="text-sm text-muted-foreground">{mode==="cohort"?"Агрегаты только по заявкам, доступным на основной доске при действующем глобальном праве аналитики. Период относится к дате создания; состояние этапов — на момент расчёта.":"Агрегаты по доступным на основной доске заявкам; отдельное право просмотра истории не требуется. Период относится к моменту перехода. Длительности по правилам, действовавшим при создании заявки, для закрытых посещений этапов."}</p>
  <form className="flex flex-wrap items-end gap-3" onSubmit={e=>{e.preventDefault();if(!problem){if(period.from===draft.from&&period.until===draft.until)void active.refetch();else setPeriod({...draft});}}}>
   <label className="text-sm">С даты<Input className="mt-1" type="date" value={draft.from} onChange={e=>setDraft(p=>({...p,from:e.target.value}))}/></label>
   <label className="text-sm">До даты (не включая)<Input className="mt-1" type="date" value={draft.until} onChange={e=>setDraft(p=>({...p,until:e.target.value}))}/></label>
   <Button type="submit" disabled={!!problem||active.isFetching}>Рассчитать</Button>
  </form>
  {problem&&<p role="alert" className="text-sm text-destructive">{problem}</p>}
  {mode==="cohort"?(result.isError?<ErrorState error={result.error} onRetry={()=>result.refetch()}/>:result.isFetching||!result.data?<LoadingState/>:<AnalyticsResults data={result.data}/>):(flow.isError?<ErrorState error={flow.error} onRetry={()=>flow.refetch()}/>:flow.isFetching||!flow.data?<LoadingState/>:<FlowResults data={flow.data}/>)}
  </>}
 </div>;
}
export function AnalyticsResults({data}:{data:AnalyticsOverview}){
 return <div className="space-y-5">
  <p className="text-sm text-muted-foreground">Период: {data.from} — {data.until} (не включая). {data.timezone}. Рассчитано: {formatSystemTime(data.as_of,data.timezone)}.</p>
  <div className="grid gap-3 sm:grid-cols-3">{[["Создано за период",data.created],["Незавершённые сейчас",data.open_now],["На конечных этапах сейчас",data.terminal_now]].map(([label,count])=><div key={label} className="rounded-lg border bg-card p-4"><p className="text-sm text-muted-foreground">{label}</p><p className="mt-2 text-2xl font-semibold tabular-nums">{count}</p></div>)}</div>
  <section className="space-y-2"><h2 className="font-semibold">Создание по дням</h2>
   <div className="max-h-64 overflow-auto rounded-md border"><table className="w-full text-sm"><thead className="sticky top-0 bg-card text-left"><tr><th scope="col" className="p-2">Дата</th><th scope="col" className="p-2">Заявки</th></tr></thead><tbody>{data.created_by_day.map(d=><tr key={d.day} className="border-t"><td className="p-2">{d.day}</td><td className="p-2 tabular-nums">{d.count}</td></tr>)}</tbody></table></div>
  </section>
  <section className="space-y-2"><h2 className="font-semibold">Текущее распределение по этапам</h2>
   {!data.stage_distribution.length?<p role="status" className="text-sm text-muted-foreground">Нет доступных заявок за период.</p>:<div className="overflow-x-auto rounded-md border"><table className="w-full text-sm"><thead className="bg-card text-left"><tr><th scope="col" className="p-2">Доска</th><th scope="col" className="p-2">Колонка</th><th scope="col" className="p-2">Заявки</th></tr></thead><tbody>{data.stage_distribution.map(s=><tr key={s.version_id+":"+s.stage_id} className="border-t"><td className="p-2">{s.process_name}{s.configuration_from?<span className="block text-xs text-muted-foreground">Правила с {formatSystemTime(s.configuration_from,data.timezone)}</span>:null}</td><td className="p-2">{s.stage_name}{s.terminal?" (конечный)":""}</td><td className="p-2 tabular-nums">{s.count}</td></tr>)}</tbody></table></div>}
  </section>
 </div>;
}

const timeModeLabel=(mode:"calendar"|"working")=>mode==="working"?"Рабочее время":"Календарное время";
export function FlowResults({data}:{data:FlowAnalytics}){
 const outcomes=[["Успех",data.outcomes.success],["Неуспех",data.outcomes.failure],["Отмена",data.outcomes.cancelled],["Другие",data.outcomes.other],["Не классифицировано",data.outcomes.unclassified]];
 return <div className="space-y-5">
  <p className="text-sm text-muted-foreground">Период переходов: {data.from} — {data.until} (не включая). {data.timezone}. Рассчитано: {formatSystemTime(data.as_of,data.timezone)}.</p>
  {data.excluded_incomplete_requests!=="0"&&<p role="status" className="rounded-md border p-3 text-sm">Исключено заявок с неполной или противоречивой историей: {data.excluded_incomplete_requests}.</p>}
  <div className="grid gap-3 sm:grid-cols-2">{[["Переходы за период",data.transitions],["Входы на конечные этапы",data.terminal_entries]].map(([label,count])=><div key={label} className="rounded-lg border bg-card p-4"><p className="text-sm text-muted-foreground">{label}</p><p className="mt-2 text-2xl font-semibold tabular-nums">{count}</p></div>)}</div>
  <section className="space-y-2"><h2 className="font-semibold">Результаты завершения</h2><div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-5">{outcomes.map(([label,count])=><div key={label} className="rounded-md border bg-card p-3"><p className="text-sm">{label}</p><p className="text-xl tabular-nums">{count}</p></div>)}</div></section>
  <section className="space-y-2"><h2 className="font-semibold">Длительность и SLA доски</h2><p className="text-sm text-muted-foreground">Модели времени не смешиваются. Lead Time — от создания, Cycle Time — от первого входа на настроенный этап. Отсутствие точки старта исключает заявку из Cycle Time. SLA доски сравнивается с Lead Time всех конечных результатов.</p>
   {!data.duration_by_mode.length?<p role="status">Нет конечных результатов за период.</p>:data.duration_by_mode.map(m=><div key={m.time_mode} className="space-y-2 rounded-md border bg-card p-3">
    <h3 className="font-medium">{timeModeLabel(m.time_mode)}</h3>
    <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">{[["Lead Time · среднее",m.lead_mean_seconds],["Lead Time · медиана",m.lead_median_seconds],["Cycle Time · среднее",m.cycle_mean_seconds],["Cycle Time · медиана",m.cycle_median_seconds]].map(([label,value])=><div key={label}><p className="text-xs text-muted-foreground">{label}</p><p className="text-lg tabular-nums">{formatFlowDuration(value??null)}</p></div>)}</div>
    <p className="text-sm">Lead Time рассчитан: {m.lead_measured} / {m.terminals}. Cycle Time: {m.cycle_measured} / {m.terminals}.</p>
    <p className="text-sm">Превышения SLA доски: {m.process_sla_breached} / {m.process_sla_measured} с измеренным нормативом.</p>
   </div>)}
  </section>
  <section className="space-y-2"><h2 className="font-semibold">Закрытые посещения этапов</h2>
   <p className="text-sm text-muted-foreground">Повторные посещения учитываются отдельно и суммируются. SLA этапа проверяется для каждого посещения. Открытые посещения не включены. «—» означает отсутствие расчётной длительности.</p>
   {!data.stage_visits.length?<p role="status">Нет доступных завершённых посещений.</p>:<div className="overflow-x-auto rounded-md border"><table className="w-full text-sm"><thead className="bg-card text-left"><tr>{["Доска","Колонка","Модель времени","Измерено / всего","Сумма","Среднее","Медиана","SLA превышено / измерено"].map(h=><th key={h} scope="col" className="p-2">{h}</th>)}</tr></thead><tbody>{data.stage_visits.map(s=><tr key={s.version_id+":"+s.stage_id} className="border-t"><td className="p-2">{s.process_name}{s.configuration_from?<span className="block text-xs text-muted-foreground">Правила с {formatSystemTime(s.configuration_from,data.timezone)}</span>:null}</td><td className="p-2">{s.stage_name}</td><td className="p-2">{timeModeLabel(s.time_mode)}</td><td className="p-2 tabular-nums">{s.measured_visits} / {s.visits}</td><td className="p-2">{formatFlowDuration(s.total_seconds)}</td><td className="p-2">{formatFlowDuration(s.mean_seconds)}</td><td className="p-2">{formatFlowDuration(s.median_seconds)}</td><td className="p-2 tabular-nums">{s.sla_breached} / {s.sla_measured}</td></tr>)}</tbody></table></div>}
  </section>
 </div>;
}
