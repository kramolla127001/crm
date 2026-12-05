import { createFileRoute } from "@tanstack/react-router";
import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useMe } from "@/hooks/use-auth";
import { hasPermission } from "@/lib/permissions";
import { useTasks } from "@/hooks/use-data";
import { fetchRejectionsBetween,qk } from "@/lib/api";
import { PageHeader,LoadingState,ErrorState } from "@/components/common";
import { STATUS_LABELS } from "@/lib/labels";
import { MonthPicker, getInitialAnalyticsMonth } from "@/components/analytics/month-picker";
import { currentQueue, inPeriod, monthBounds, summarizeMonth } from "@/lib/production-metrics";
import type { TaskStatus } from "@/lib/types";
export const Route=createFileRoute("/_app/analytics")({component:AnalyticsPage});
function AnalyticsPage(){
 const me=useMe();
 if(!hasPermission(me,"analytics.view"))return <p>Нет доступа к аналитике.</p>;
 return <ProductionAnalytics/>;
}
function ProductionAnalytics(){
 const me=useMe(),data=useTasks();
 const [month,setMonth]=useState(getInitialAnalyticsMonth);
 const {start:from,end:until}=monthBounds(month);
 const start=new Date(from).toISOString(), end=new Date(until).toISOString();
 const isHead=hasPermission(me,"analytics.rejections");
 const review=useQuery({queryKey:qk.analytics(month),queryFn:()=>fetchRejectionsBetween(start,end),enabled:isHead});
 const tasks=useMemo(()=>data.tasks.filter(t=>inPeriod(t.created_at,from,until)),[data.tasks,from,until]);
 const periods=useMemo(()=>[-2,-1,0].map(offset=>{
   const range=monthBounds(month,offset);
   return {start:range.start,...summarizeMonth(data.tasks,range.start,range.end)};
 }),[month,data.tasks]);
 const selected=periods[2]!;
 const queue=currentQueue(data.tasks,Date.now());
 const statuses=Object.entries(tasks.reduce<Record<string,number>>((acc,t)=>{acc[t.status]=(acc[t.status]??0)+1;return acc},{}));
 const categories=Object.entries(tasks.reduce<Record<string,number>>((acc,t)=>{const name=t.category?.name??t.category_id;acc[name]=(acc[name]??0)+1;return acc},{}));
 const employees=useMemo(()=>{
  const stats=new Map<string,{count:number;rejected:number;repeat:number;ai:number;design:number}>();
  for(const t of tasks)if(t.creator_id){const v=stats.get(t.creator_id)??{count:0,rejected:0,repeat:0,ai:0,design:0};v.count++;stats.set(t.creator_id,v)}
  for(const raw of review.data??[]){
   const r=raw as typeof raw & {creator_id?:string;stage?:string;cycle?:number};
   if(!r.creator_id)continue;
   const v=stats.get(r.creator_id)??{count:0,rejected:0,repeat:0,ai:0,design:0};
   v.rejected++;if((r.cycle??0)>1)v.repeat++;
   if(r.stage==="design")v.design++;else v.ai++;
   stats.set(r.creator_id,v)
  }
  return [...stats].map(([id,v])=>({id,name:data.profiles.map.get(id)?.full_name??id,...v})).sort((a,b)=>b.rejected-a.rejected);
 },[tasks,review.data,data.profiles.map]);
 if(data.isPending)return <LoadingState/>;
 if(data.error)return <ErrorState error={data.error} onRetry={()=>data.refetch()}/>;
 return <div className="space-y-5">
 <PageHeader title="Аналитика производства" actions={<MonthPicker value={month} onChange={setMonth}/>}/>
 <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
   <Metric label="Создано заявок" value={selected.created} detail="По дате создания"/>
   <Metric label="Завершено заявок" value={selected.finished} detail="По дате завершения"/>
   <Metric label="Цикл производства" value={formatDays(selected.medianDays)} detail="Медиана от создания до завершения"/>
   <Metric label="Сдано в срок" value={formatRate(selected)} detail={`${selected.onTime} из ${selected.scheduled} завершённых с дедлайном`}/>
 </div>
 <section className="space-y-3 rounded-xl border bg-card p-5">
   <h2 className="font-semibold">Динамика производства</h2>
   <div className="overflow-x-auto"><table className="w-full text-left text-sm">
   <thead><tr>{["Месяц (UTC)","Создано","Завершено","Цикл, медиана","В срок"].map(h=><th key={h} scope="col" className="whitespace-nowrap px-2 py-2">{h}</th>)}</tr></thead>
   <tbody>{periods.map(p=><tr key={p.start} className="border-t">
     <th scope="row" className="px-2 py-2 font-medium">{monthLabel.format(p.start)}{monthLabel.format(p.start)===monthLabel.format(Date.now()) && " · по сегодня"}</th>
     {[p.created,p.finished,formatDays(p.medianDays),formatRate(p)].map((v,i)=><td key={i} className="px-2 py-2 tabular-nums">{v}</td>)}
   </tr>)}</tbody></table></div>
 </section>
 <section className="rounded-xl border bg-card p-5">
   <h2 className="font-semibold">Открытые заявки сейчас</h2>
   <p className="mt-2 text-sm">Всего <b>{queue.total}</b> · Из них с истёкшим дедлайном <b>{queue.overdue}</b></p>
 </section>
 <div className="grid gap-4 md:grid-cols-2">
 <section className="rounded-xl border bg-card p-5 space-y-2"><h2 className="font-semibold">Текущий статус заявок, созданных за месяц</h2>{statuses.map(([k,n])=><div key={k} className="flex justify-between text-sm"><span>{STATUS_LABELS[k as TaskStatus]??k}</span><b>{n}</b></div>)}{!statuses.length&&<p className="text-sm text-muted-foreground">Нет заявок</p>}</section>
 <section className="rounded-xl border bg-card p-5 space-y-2"><h2 className="font-semibold">Создано за месяц по воронкам</h2>{categories.map(([k,n])=><div key={k} className="flex justify-between text-sm"><span>{k}</span><b>{n}</b></div>)}{!categories.length&&<p className="text-sm text-muted-foreground">Нет заявок</p>}</section></div>
 {isHead&&<section className="rounded-xl border bg-card p-5 space-y-3">
 <h2 className="font-semibold">Доработки сотрудников</h2>
 {review.data && <p className="text-sm text-muted-foreground">За месяц: {review.data.length} замечаний по {new Set(review.data.map(r=>r.task_id)).size} заявкам.{review.data.length===5000 && " Показаны последние 5 000 замечаний."}</p>}
 {review.isPending?<LoadingState/>:review.error?<ErrorState error={review.error} onRetry={()=>review.refetch()}/>:<div className="overflow-x-auto"><table className="w-full text-sm"><thead><tr className="border-b text-left"><th className="p-2">Исполнитель</th><th>Создано за месяц</th><th>Правки AI</th><th>Правки дизайна</th><th>Повторные</th></tr></thead><tbody>{employees.map(x=><tr className="border-b" key={x.id}><td className="p-2">{x.name}</td><td>{x.count}</td><td>{x.ai}</td><td>{x.design}</td><td>{x.repeat}</td></tr>)}</tbody></table></div>}
 </section>}
 </div>
}
const monthLabel = new Intl.DateTimeFormat("ru-RU",{month:"long",year:"numeric",timeZone:"UTC"});
const decimals = new Intl.NumberFormat("ru-RU",{maximumFractionDigits:1});

function formatDays(days:number|null) {
  return days===null ? "—" : decimals.format(days)+" дн.";
}
function formatRate(metric:{onTime:number;scheduled:number}) {
  return metric.scheduled ? decimals.format(100*metric.onTime/metric.scheduled)+" %" : "—";
}
function Metric({label,value,detail}:{label:string;value:string|number;detail:string}) {
  return <section className="rounded-xl border bg-card p-5">
    <h2 className="text-sm text-muted-foreground">{label}</h2>
    <p className="my-1 text-3xl font-semibold tabular-nums">{value}</p>
    <p className="text-xs text-muted-foreground">{detail}</p>
  </section>;
}
