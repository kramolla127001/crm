import {useState} from "react";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {defaultWorkCalendar,outcomeLabels,policyProblems,type AnalyticsPolicy,type TerminalOutcome,type WorkCalendar,type WorkInterval} from "@/lib/analytics-policy";
import type {ProcessStage} from "@/lib/api/processes";

const days=["Понедельник","Вторник","Среда","Четверг","Пятница","Суббота","Воскресенье"];
function timeLabel(n:number){return Number.isInteger(n)&&n>=0&&n<=1440?String(Math.floor(n/60)).padStart(2,"0")+":"+String(n%60).padStart(2,"0"):"—";}
function Intervals({label,items,readOnly,onChange}:{label:string;items:WorkInterval[];readOnly:boolean;onChange:(items:WorkInterval[])=>void}){
 return <fieldset disabled={readOnly} className="space-y-2 rounded-md border p-3">
  <legend className="px-1 text-sm font-medium">{label}</legend>
  {!items.length&&<p className="text-sm text-muted-foreground">Нерабочий день</p>}
  {items.map(([a,b],i)=><div key={i} className="flex flex-wrap items-end gap-2">
   <label className="text-xs">Начало, мин<Input type="number" min={0} max={1439} className="w-24" value={a} onChange={e=>onChange(items.map((x,j)=>j===i?[Number(e.target.value),b]:x))}/></label>
   <label className="text-xs">Конец, мин<Input type="number" min={1} max={1440} className="w-24" value={b} onChange={e=>onChange(items.map((x,j)=>j===i?[a,Number(e.target.value)]:x))}/></label>
   <span className="p-2 text-sm tabular-nums">{timeLabel(a)} — {timeLabel(b)}</span>
   <Button type="button" size="sm" variant="outline" onClick={()=>onChange(items.filter((_,j)=>i!==j))}>Удалить</Button>
  </div>)}
  <Button type="button" size="sm" variant="outline" disabled={readOnly||items.length>=8||(items.at(-1)?.[1]??0)>=1440} onClick={()=>{const start=items.at(-1)?.[1]??540;onChange([...items,[start,Math.min(start+60,1440)]]);}}>Добавить интервал</Button>
 </fieldset>;
}
export function AnalyticsPolicyEditor({policy,stages,readOnly,onChange}:{policy:AnalyticsPolicy;stages:ProcessStage[];readOnly:boolean;onChange:(p:AnalyticsPolicy)=>void}){
 const [exceptionDate,setExceptionDate]=useState("");
 const problems=policyProblems(policy,stages);
 const cal=policy.calendar;
 const changeCalendar=(calendar:WorkCalendar)=>onChange({...policy,calendar});
 function setOutcome(id:string,value:string){
  const next={...policy.outcomes};if(value)next[id]=value as TerminalOutcome;else delete next[id];
  onChange({...policy,outcomes:next});
 }
 function setStageSla(id:string,value:string){
  const next={...policy.stage_sla_minutes};if(value==="")delete next[id];else next[id]=Number(value);
  onChange({...policy,stage_sla_minutes:next});
 }
 const validException=exceptionDate>="2000-01-01"&&exceptionDate<="2100-12-31"&&!!cal&&!Object.hasOwn(cal.exceptions,exceptionDate)&&Object.keys(cal.exceptions).length<366;
 return <section className="space-y-4 rounded-lg border bg-card p-4">
  <h2 className="font-semibold">Историческая аналитика и SLA</h2>
  <p className="text-sm text-muted-foreground">Настройки действуют для новых заявок; правила расчёта ранее созданных заявок сохраняются.</p>
  <fieldset disabled={readOnly} className="space-y-3">
   <label className="block text-sm">Учёт времени<select className="mt-1 block w-full rounded-md border bg-background p-2" value={policy.time_mode??"calendar"} onChange={e=>{const time_mode=e.target.value==="working"?"working":"calendar";onChange({...policy,time_mode,...(time_mode==="working"&&!cal?{calendar:defaultWorkCalendar()}:{})});}}><option value="calendar">Календарное время</option><option value="working">Рабочий календарь</option></select></label>
   {policy.time_mode==="working"&&cal&&<div className="space-y-3">
    <label className="block text-sm">Часовой пояс календаря<Input value={cal.timezone} onChange={e=>changeCalendar({...cal,timezone:e.target.value})} placeholder="Europe/Moscow"/></label>
    <p className="text-sm text-muted-foreground">Интервалы в минутах от полуночи: 540 = 09:00, 1080 = 18:00, 1440 = 24:00. Ночные смены разделяйте по датам. Шаблон при первом включении — Пн–Пт 09:00–18:00 UTC; проверьте его перед сохранением.</p>
    <div className="grid gap-3 md:grid-cols-2">{days.map((day,i)=><Intervals key={day} label={day} items={cal.week[String(i+1)]??[]} readOnly={readOnly} onChange={items=>changeCalendar({...cal,week:{...cal.week,[String(i+1)]:items}})}/>)}</div>
    <h3 className="font-medium">Исключения календаря</h3>
    <p className="text-sm text-muted-foreground">Исключение заменяет расписание дня; пустой список — выходной.</p>
    <div className="flex items-end gap-2"><label className="text-sm">Дата<Input type="date" min="2000-01-01" max="2100-12-31" value={exceptionDate} onChange={e=>setExceptionDate(e.target.value)}/></label><Button type="button" variant="outline" disabled={readOnly||!validException} onClick={()=>{changeCalendar({...cal,exceptions:{...cal.exceptions,[exceptionDate]:[]}});setExceptionDate("");}}>Добавить дату</Button></div>
    {Object.entries(cal.exceptions).sort(([a],[b])=>a.localeCompare(b)).map(([date,items])=><div key={date} className="space-y-1"><Intervals label={date} items={items} readOnly={readOnly} onChange={value=>changeCalendar({...cal,exceptions:{...cal.exceptions,[date]:value}})}/><Button type="button" variant="ghost" size="sm" onClick={()=>{const exceptions={...cal.exceptions};delete exceptions[date];changeCalendar({...cal,exceptions});}}>Удалить исключение</Button></div>)}
   </div>}
   <label className="block text-sm">Начало Cycle Time<select className="mt-1 block w-full rounded-md border bg-background p-2" value={policy.cycle_start_stage_id??""} onChange={e=>onChange({...policy,cycle_start_stage_id:e.target.value||null})}><option value="">Не настроено</option>{stages.filter(s=>!s.is_terminal).map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select></label>
   <h3 className="font-medium">Классификация конечных этапов</h3>
   {stages.filter(s=>s.is_terminal).map(s=><label key={s.id} className="block text-sm">{s.name}<select className="mt-1 block w-full rounded-md border bg-background p-2" value={policy.outcomes?.[s.id]??""} onChange={e=>setOutcome(s.id,e.target.value)}><option value="">Не классифицирован</option>{Object.entries(outcomeLabels).map(([k,label])=><option key={k} value={k}>{label}</option>)}</select></label>)}
   <h3 className="font-medium">Нормативы SLA</h3>
   <p className="text-sm text-muted-foreground">Минуты в выбранной модели времени. Пустое значение — норматив отсутствует. SLA доски относится ко времени от создания до конечного этапа; SLA этапа — к отдельному закрытому посещению.</p>
   <label className="block text-sm">SLA доски, мин<Input type="number" min={1} max={5256000} value={policy.process_sla_minutes??""} onChange={e=>onChange({...policy,process_sla_minutes:e.target.value===""?null:Number(e.target.value)})}/></label>
   {stages.filter(s=>!s.is_terminal).map(s=><label key={s.id} className="block text-sm">SLA: {s.name}, мин<Input type="number" min={1} max={5256000} value={policy.stage_sla_minutes?.[s.id]??""} onChange={e=>setStageSla(s.id,e.target.value)}/></label>)}
  </fieldset>
  {problems.map(p=><p key={p} role="alert" className="text-sm text-destructive">{p}</p>)}
 </section>;
}
