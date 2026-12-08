export type TimeMode="calendar"|"working";
export type TerminalOutcome="success"|"failure"|"cancelled"|"other";
export type WorkInterval=[number,number];
export type WorkCalendar={timezone:string;week:Record<string,WorkInterval[]>;exceptions:Record<string,WorkInterval[]>};
export type AnalyticsPolicy={time_mode?:TimeMode;calendar?:WorkCalendar;cycle_start_stage_id?:string|null;outcomes?:Record<string,TerminalOutcome>;process_sla_minutes?:number|null;stage_sla_minutes?:Record<string,number>};
type Stage={id:string;is_terminal:boolean};
export const outcomeLabels:Record<TerminalOutcome,string>={success:"Успех",failure:"Отказ / неуспех",cancelled:"Отмена",other:"Другой результат"};
export const defaultWorkCalendar=():WorkCalendar=>({timezone:"UTC",week:Object.fromEntries(["1","2","3","4","5"].map(day=>[day,[[540,1080]] as WorkInterval[]])),exceptions:{}});
export function policyProblems(policy:AnalyticsPolicy|undefined,stages:Stage[]):string[]{
 if(!policy)return [];
 const issues:string[]=[];
 const sla=(n:number)=>Number.isInteger(n)&&n>=1&&n<=5256000;
 const validIntervals=(items:WorkInterval[])=>items.length<=8&&items.every(([a,b],i)=>Number.isInteger(a)&&Number.isInteger(b)&&a>=0&&b>a&&b<=1440&&(i===0||a>=items[i-1]![1]));
 const cal=policy.calendar;
 if(policy.time_mode==="working"&&!cal)issues.push("Настройте рабочий календарь.");
 if(cal){
  try{if(cal.timezone.length>100||/^(posix|right)\//.test(cal.timezone))throw Error();new Intl.DateTimeFormat("ru-RU",{timeZone:cal.timezone});}catch{issues.push("Укажите допустимый часовой пояс календаря.");}
  if(Object.entries(cal.week).some(([k,v])=>!["1","2","3","4","5","6","7"].includes(k)||!validIntervals(v)))issues.push("Проверьте рабочие интервалы недели: порядок, границы и отсутствие пересечений.");
  if(Object.keys(cal.exceptions).length>366||Object.entries(cal.exceptions).some(([k,v])=>{const d=new Date(k+"T00:00:00Z");return !/^\d{4}-\d{2}-\d{2}$/.test(k)||k<"2000-01-01"||k>"2100-12-31"||!Number.isFinite(d.getTime())||d.toISOString().slice(0,10)!==k||!validIntervals(v);}))issues.push("Проверьте даты исключений и рабочие интервалы.");
 }
 if(policy.cycle_start_stage_id!=null&&!stages.some(s=>s.id===policy.cycle_start_stage_id&&!s.is_terminal))issues.push("Точка начала Cycle Time должна быть неконечным этапом этой версии.");
 if(Object.entries(policy.outcomes??{}).some(([k,v])=>!stages.some(s=>s.id===k&&s.is_terminal)||!Object.hasOwn(outcomeLabels,v)))issues.push("Результаты можно назначать только конечным этапам этой версии.");
 if(policy.process_sla_minutes!=null&&!sla(policy.process_sla_minutes))issues.push("SLA процесса: целое число минут от 1 до 5256000.");
 if(Object.entries(policy.stage_sla_minutes??{}).some(([k,v])=>!stages.some(s=>s.id===k&&!s.is_terminal)||!sla(v)))issues.push("Проверьте SLA неконечных этапов: целое число минут от 1 до 5256000.");
 return issues;
}
/** Clone stage-linked configuration without retaining source-stage identities. */
export function remapAnalyticsPolicy(policy:AnalyticsPolicy,ids:ReadonlyMap<string,string>):AnalyticsPolicy{
 const result:AnalyticsPolicy={...policy};
 if(policy.calendar)result.calendar={...policy.calendar,week:cloneDays(policy.calendar.week),exceptions:cloneDays(policy.calendar.exceptions)};
 if(policy.cycle_start_stage_id!=null)result.cycle_start_stage_id=ids.get(policy.cycle_start_stage_id)??null;
 if(policy.outcomes)result.outcomes=Object.fromEntries(Object.entries(policy.outcomes).flatMap(([k,v])=>ids.has(k)?[[ids.get(k)!,v]]:[]));
 if(policy.stage_sla_minutes)result.stage_sla_minutes=Object.fromEntries(Object.entries(policy.stage_sla_minutes).flatMap(([k,v])=>ids.has(k)?[[ids.get(k)!,v]]:[]));
 return result;
}
function cloneDays(days:Record<string,WorkInterval[]>):Record<string,WorkInterval[]>{return Object.fromEntries(Object.entries(days).map(([k,v])=>[k,v.map(([a,b])=>[a,b] as WorkInterval)]));}
export function pruneAnalyticsPolicy(policy:AnalyticsPolicy,stages:Stage[]):AnalyticsPolicy{
 const result=remapAnalyticsPolicy(policy,new Map(stages.map(s=>[s.id,s.id])));
 if(result.cycle_start_stage_id!=null&&!stages.some(s=>s.id===result.cycle_start_stage_id&&!s.is_terminal))result.cycle_start_stage_id=null;
 if(result.outcomes)result.outcomes=Object.fromEntries(Object.entries(result.outcomes).filter(([id])=>stages.some(s=>s.id===id&&s.is_terminal)));
 if(result.stage_sla_minutes)result.stage_sla_minutes=Object.fromEntries(Object.entries(result.stage_sla_minutes).filter(([id])=>stages.some(s=>s.id===id&&!s.is_terminal)));
 return result;
}
