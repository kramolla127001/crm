import {gateway} from "../local-client";
import {analyticsPeriodProblem,analyticsMonth} from "./canonical-analytics";
export const reportMetrics={
 cohort:["created","open_now","terminal_now","created_by_day","stage_distribution","by_process","by_department","by_team"],
 flow:["transitions","terminal_entries","outcomes","duration_by_mode","stage_visits","process_sla","stage_sla"]
} as const;
export type ReportMode=keyof typeof reportMetrics;
export type ReportMetric=typeof reportMetrics[ReportMode][number];
export const metricLabels:Record<ReportMetric,string>={
 created:"Создано за период",open_now:"Незавершённые сейчас",terminal_now:"На конечных этапах сейчас",created_by_day:"Создание по дням",stage_distribution:"Текущее распределение по этапам",by_process:"Когорта по доскам",by_department:"Когорта по подразделениям",by_team:"Когорта по командам",
 transitions:"Переходы за период",terminal_entries:"Входы на конечные этапы",outcomes:"Результаты завершения",duration_by_mode:"Lead Time и Cycle Time по модели времени",stage_visits:"Длительность посещений этапов",process_sla:"SLA досок по модели времени",stage_sla:"SLA этапов"
};
export const reportPeriods={fixed:"Фиксированный период",current_month:"Текущий месяц",previous_month:"Предыдущий месяц",last_7_days:"Последние 7 календарных дней (включая сегодня)",last_30_days:"Последние 30 календарных дней (включая сегодня)"} as const;
export type ReportPeriod=keyof typeof reportPeriods;
export type ReportConfig={version:1;mode:ReportMode;period?:ReportPeriod;from:string;until:string;process_id:string|null;metrics:ReportMetric[]};
export type SavedReport={id:string;name:string;config:ReportConfig;archived:boolean;revision:string;updated_at:string};
export type ProcessOption={id:string;name:string;board_id?:string|null};
export type ReportResult={from:string;until:string;timezone:string;as_of:string;excluded_incomplete_requests:string;metrics:Partial<Record<ReportMetric,string|Record<string,string>|Record<string,string|number|boolean|null>[]>>};
// Breakdown metrics are opt-in to avoid changing legacy defaults and query work.
function defaultMetrics(mode:ReportMode):ReportMetric[]{return mode==="cohort"?["created","open_now","terminal_now","created_by_day","stage_distribution"]:[...reportMetrics.flow];}
export function defaultReport(timezone:string,mode:ReportMode="cohort"):ReportConfig{return {version:1,mode,...analyticsMonth(timezone),process_id:null,metrics:defaultMetrics(mode)};}
export function reportConfigProblem(config:ReportConfig):string|null{
 if(config.version!==1||!Object.hasOwn(reportMetrics,config.mode))return "Версия или тип отчёта не поддерживаются.";
 const allowed:readonly string[]=reportMetrics[config.mode];
 if(!config.metrics.length||new Set(config.metrics).size!==config.metrics.length||config.metrics.some(k=>!allowed.includes(k)))return "Выберите уникальные показатели выбранного типа отчёта.";
 if(config.process_id!==null&&!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(config.process_id))return "Некорректная доска.";
 if(config.period!==undefined&&!Object.hasOwn(reportPeriods,config.period))return "Некорректный режим периода.";
 return analyticsPeriodProblem(config.from,config.until);
}
export function reportPeriodLabel(config:ReportConfig):string{return !config.period||config.period==="fixed"?config.from+" — "+config.until+" (не включая)":reportPeriods[config.period];}
export function switchReportMode(config:ReportConfig,mode:ReportMode):ReportConfig{return {...config,mode,metrics:defaultMetrics(mode)};}
export function moveReportMetric(config:ReportConfig,metric:ReportMetric,step:-1|1):ReportConfig{
 const metrics=[...config.metrics],i=metrics.indexOf(metric),j=i+step;
 if(i<0||j<0||j>=metrics.length)return config;
 [metrics[i],metrics[j]]=[metrics[j]!,metrics[i]!];return {...config,metrics};
}
export function reportNameProblem(name:string):string|null{return !name.trim()||[...name.trim()].length>120||[...name].some(ch=>{const code=ch.charCodeAt(0);return code<32||(code>=127&&code<=159);})?"Название отчёта: от 1 до 120 символов без управляющих символов.":null;}
export const listReports=()=>gateway<{items:SavedReport[]}>("crm_reports_list",{});
export const saveReport=(name:string,config:ReportConfig,report:SavedReport|null)=>gateway<SavedReport>("crm_report_save",{name:name.trim(),config,report_id:report?.id??null,revision:report?.revision??null});
export const archiveReport=(report:SavedReport,archived:boolean)=>gateway<SavedReport>("crm_report_archive_set",{report_id:report.id,revision:report.revision,archived});
export const listReportProcesses=(after:string|null=null)=>gateway<{items:ProcessOption[];next_after:string|null}>("crm_report_processes",{after});
export const runReport=(config:ReportConfig)=>gateway<ReportResult>("crm_report_run",{config});

export type DrilldownBucket=Record<string,string|null>;
export type DrilldownPage={items:{id:string;number:string;created_at:string;event_id?:string;event_revision?:string;stage_name?:string;to_stage_name?:string;entered?:string;departed?:string;time_mode?:string;seconds?:string|null;actual_seconds?:string|null;target_seconds?:string|null;overrun_seconds?:string|null;sla_breached?:boolean}[];next_after:string|null;as_of:string};
export function drilldownBucket(metric:ReportMetric,column:string,row?:Record<string,string|number|boolean|null>):DrilldownBucket|null{
 if(!row){
  if(metric==="outcomes"&&["success","failure","cancelled","other","unclassified"].includes(column))return {outcome:column};
  return (["created","open_now","terminal_now","transitions","terminal_entries"] as string[]).includes(metric)?{}:null;
 }
 const timeMode=row["time_mode"]==="calendar"||row["time_mode"]==="working"?row["time_mode"]:null;
 const slaCount=["measured","breached"].includes(column);
 if(timeMode&&((metric==="process_sla"&&slaCount)||(metric==="duration_by_mode"&&["terminals","lead_measured","cycle_measured"].includes(column))))return {time_mode:timeMode,count:column};
 if(timeMode&&((metric==="stage_visits"&&["visits","measured_visits"].includes(column))||(metric==="stage_sla"&&slaCount))&&typeof row["process_id"]==="string"&&typeof row["version_id"]==="string"&&typeof row["stage_id"]==="string")return {process_id:row["process_id"],version_id:row["version_id"],stage_id:row["stage_id"],time_mode:timeMode,count:column};
 if(metric==="created_by_day"&&column==="count"&&typeof row["day"]==="string")return {day:row["day"]};
 if(metric==="stage_distribution"&&column==="count"&&typeof row["process_id"]==="string"&&typeof row["version_id"]==="string"&&typeof row["stage_id"]==="string")return {process_id:row["process_id"],version_id:row["version_id"],stage_id:row["stage_id"]};
 if((["by_process","by_department","by_team"] as string[]).includes(metric)&&(["created","open_now","terminal_now"] as string[]).includes(column)&&(row["group_id"]===null||typeof row["group_id"]==="string"))return {group_id:row["group_id"],state:column};
 return null;
}
export const runDrilldown=(config:ReportConfig,result:Pick<ReportResult,"from"|"until"|"timezone">,metric:ReportMetric,bucket:DrilldownBucket,after:string|null=null)=>gateway<DrilldownPage>("crm_report_drilldown",{config:{...config,from:result.from,until:result.until,period:"fixed"},timezone:result.timezone,metric,bucket,after});
