import {createFileRoute,Link} from "@tanstack/react-router";
import {useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {PageHeader,LoadingState,ErrorState} from "@/components/common";
import {useMe} from "@/hooks/use-auth";
import {useSystemSettings} from "@/hooks/use-system-settings";
import {formatSystemTime} from "@/lib/api/system-settings";
import {analyticsMonth,analyticsPeriodProblem,getAnalyticsOverview,getModuleAvailability,type AnalyticsOverview} from "@/lib/api/canonical-analytics";

export const Route=createFileRoute("/_app/canonical-analytics")({component:AnalyticsPage});
export function AnalyticsPage(){
 const me=useMe();
 const {timezone}=useSystemSettings();
 return me.active&&me.role!=="pending"?<Workspace key={me.id} userId={me.id} timezone={timezone}/>:<p>Аналитика недоступна.</p>;
}
function Workspace({userId,timezone}:{userId:string;timezone:string}){
 const availability=useQuery({queryKey:["crm-module-availability",userId],queryFn:getModuleAvailability,retry:false,staleTime:0,gcTime:0});
 if(availability.isError)return <ErrorState error={availability.error} onRetry={()=>availability.refetch()}/>;
 if(!availability.data||availability.isFetching)return <LoadingState/>;
 if(!availability.data.canonical_analytics)return <div className="space-y-3"><PageHeader title="Универсальная аналитика"/><p role="status">Модуль отключён владельцем.</p><Button asChild variant="outline"><Link to="/requests">К заявкам</Link></Button></div>;
 return <AnalyticsWorkspace key={timezone} userId={userId} timezone={timezone}/>;
}
function AnalyticsWorkspace({userId,timezone}:{userId:string;timezone:string}){
 const [draft,setDraft]=useState(()=>analyticsMonth(timezone)),[period,setPeriod]=useState(()=>analyticsMonth(timezone));
 const problem=analyticsPeriodProblem(draft.from,draft.until);
 const result=useQuery({queryKey:["crm-analytics-overview",userId,period.from,period.until,timezone],queryFn:()=>getAnalyticsOverview(period.from,period.until),retry:false,staleTime:0,gcTime:0});
 return <div className="space-y-5">
  <PageHeader title="Универсальная аналитика"/>
  <p className="text-sm text-muted-foreground">Только заявки, доступные вам по текущим серверным разрешениям. Период относится к дате создания; состояние этапов — на момент расчёта.</p>
  <form className="flex flex-wrap items-end gap-3" onSubmit={e=>{e.preventDefault();if(!problem){if(period.from===draft.from&&period.until===draft.until)void result.refetch();else setPeriod({...draft});}}}>
   <label className="text-sm">С даты<Input className="mt-1" type="date" value={draft.from} onChange={e=>setDraft(p=>({...p,from:e.target.value}))}/></label>
   <label className="text-sm">До даты (не включая)<Input className="mt-1" type="date" value={draft.until} onChange={e=>setDraft(p=>({...p,until:e.target.value}))}/></label>
   <Button type="submit" disabled={!!problem||result.isFetching}>Рассчитать</Button>
  </form>
  {problem&&<p role="alert" className="text-sm text-destructive">{problem}</p>}
  {result.isError?<ErrorState error={result.error} onRetry={()=>result.refetch()}/>:result.isFetching||!result.data?<LoadingState/>:<AnalyticsResults data={result.data}/>}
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
   {!data.stage_distribution.length?<p role="status" className="text-sm text-muted-foreground">Нет доступных заявок за период.</p>:<div className="overflow-x-auto rounded-md border"><table className="w-full text-sm"><thead className="bg-card text-left"><tr><th scope="col" className="p-2">Процесс / версия</th><th scope="col" className="p-2">Этап</th><th scope="col" className="p-2">Заявки</th></tr></thead><tbody>{data.stage_distribution.map(s=><tr key={s.version_id+":"+s.stage_id} className="border-t"><td className="p-2">{s.process_name} · v{s.version_no}</td><td className="p-2">{s.stage_name}{s.terminal?" (конечный)":""}</td><td className="p-2 tabular-nums">{s.count}</td></tr>)}</tbody></table></div>}
  </section>
 </div>;
}
