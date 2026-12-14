import {gateway} from "../local-client";
export type ModuleAvailability={canonical_analytics:boolean};
export type ModuleAdmin=ModuleAvailability&{configuration_revision:string};
export type MetricCatalog={version:number;permission:string;metrics:{key:string;unit:string;basis:string}[];max_days:number;max_stage_groups:number};
export type AnalyticsOverview={timezone:string;from:string;until:string;as_of:string;created:string;open_now:string;terminal_now:string;created_by_day:{day:string;count:string}[];stage_distribution:{board_id?:string|null;column_id?:string|null;configuration_from?:string|null;process_id:string;process_name:string;version_id:string;version_no:number;stage_id:string;stage_name:string;terminal:boolean;count:string}[]};
export const getModuleAvailability=()=>gateway<ModuleAvailability>("crm_module_availability_get",{});
export const getModuleAdmin=()=>gateway<ModuleAdmin>("crm_module_admin_get",{});
export const setAnalyticsEnabled=(enabled:boolean,configuration_revision:string)=>gateway<ModuleAdmin>("crm_module_admin_set",{module_key:"canonical_analytics",enabled,configuration_revision});
export const getAnalyticsCatalog=()=>gateway<MetricCatalog>("crm_analytics_catalog",{});
export const getAnalyticsOverview=(from:string,until:string,process_id:string|null=null)=>gateway<AnalyticsOverview>("crm_analytics_overview",{from,until,process_id});
export function analyticsPeriodProblem(from:string,until:string):string|null{
 const parse=(v:string)=>{if(!/^\d{4}-\d{2}-\d{2}$/.test(v))return NaN;const n=Date.parse(v+"T00:00:00Z");return Number.isFinite(n)&&new Date(n).toISOString().slice(0,10)===v?n:NaN;};
 const a=parse(from),b=parse(until);
 if(!Number.isFinite(a)||!Number.isFinite(b)||from<"2000-01-01"||until>"2101-01-01"||b<=a||b-a>366*86400000)return "Выберите корректный период до 366 календарных дней.";
 return null;
}
export function analyticsMonth(timezone:string,now=new Date()):{from:string;until:string}{
 let parts:Intl.DateTimeFormatPart[];
 try{parts=new Intl.DateTimeFormat("en-CA",{timeZone:timezone,year:"numeric",month:"2-digit"}).formatToParts(now);}
 catch{parts=new Intl.DateTimeFormat("en-CA",{timeZone:"UTC",year:"numeric",month:"2-digit"}).formatToParts(now);}
 const year=Number(parts.find(p=>p.type==="year")?.value),month=Number(parts.find(p=>p.type==="month")?.value);
 return {from:new Date(Date.UTC(year,month-1,1)).toISOString().slice(0,10),until:new Date(Date.UTC(year,month,1)).toISOString().slice(0,10)};
}

export type FlowDurationMode={time_mode:"calendar"|"working";terminals:string;lead_measured:string;cycle_measured:string;lead_mean_seconds:string|null;lead_median_seconds:string|null;cycle_mean_seconds:string|null;cycle_median_seconds:string|null;process_sla_measured:string;process_sla_breached:string};
export type FlowAnalytics={timezone:string;from:string;until:string;as_of:string;transitions:string;terminal_entries:string;outcomes:Record<"success"|"failure"|"cancelled"|"other"|"unclassified",string>;duration_by_mode:FlowDurationMode[];excluded_incomplete_requests:string;stage_visits:{board_id?:string|null;column_id?:string|null;configuration_from?:string|null;process_id:string;process_name:string;version_id:string;version_no:number;stage_id:string;stage_name:string;time_mode:"calendar"|"working";visits:string;measured_visits:string;total_seconds:string|null;mean_seconds:string|null;median_seconds:string|null;sla_measured:string;sla_breached:string}[]};
export const getAnalyticsFlow=(from:string,until:string,process_id:string|null=null)=>gateway<FlowAnalytics>("crm_analytics_flow",{from,until,process_id});
export function formatFlowDuration(seconds:string|null):string{
 if(seconds===null)return "—";
 const n=Number(seconds);
 if(!Number.isFinite(n)||n<0)return "—";
 const mins=n/60;
 if(mins<1)return new Intl.NumberFormat("ru-RU",{maximumFractionDigits:1}).format(n)+" с";
 if(mins<60)return new Intl.NumberFormat("ru-RU",{maximumFractionDigits:1}).format(mins)+" мин";
 return new Intl.NumberFormat("ru-RU",{maximumFractionDigits:2}).format(mins/60)+" ч";
}
