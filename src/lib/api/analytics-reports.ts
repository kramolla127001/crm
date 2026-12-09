import {gateway} from "../local-client";
import {analyticsPeriodProblem,analyticsMonth} from "./canonical-analytics";
export const reportMetrics={
 cohort:["created","open_now","terminal_now","created_by_day","stage_distribution","by_process","by_department","by_team"],
 flow:["transitions","terminal_entries","outcomes","duration_by_mode","stage_visits","process_sla","stage_sla"]
} as const;
export type ReportMode=keyof typeof reportMetrics;
export type ReportMetric=typeof reportMetrics[ReportMode][number];
export const metricLabels:Record<ReportMetric,string>={
 created:"Создано за период",open_now:"Незавершённые сейчас",terminal_now:"На конечных этапах сейчас",created_by_day:"Создание по дням",stage_distribution:"Текущее распределение по этапам",by_process:"Когорта по бизнес-процессам",by_department:"Когорта по подразделениям",by_team:"Когорта по командам",
 transitions:"Переходы за период",terminal_entries:"Входы на конечные этапы",outcomes:"Результаты завершения",duration_by_mode:"Lead Time и Cycle Time по модели времени",stage_visits:"Длительность посещений этапов",process_sla:"SLA процессов по модели времени",stage_sla:"SLA этапов"
};
export const reportPeriods={fixed:"Фиксированный период",current_month:"Текущий месяц",previous_month:"Предыдущий месяц",last_7_days:"Последние 7 календарных дней (включая сегодня)",last_30_days:"Последние 30 календарных дней (включая сегодня)"} as const;
export type ReportPeriod=keyof typeof reportPeriods;
export type ReportConfig={version:1;mode:ReportMode;period?:ReportPeriod;from:string;until:string;process_id:string|null;metrics:ReportMetric[]};
export type SavedReport={id:string;name:string;config:ReportConfig;archived:boolean;revision:string;updated_at:string};
export type ProcessOption={id:string;name:string};
export type ReportResult={from:string;until:string;timezone:string;as_of:string;excluded_incomplete_requests:string;metrics:Partial<Record<ReportMetric,string|Record<string,string>|Record<string,string|number|boolean|null>[]>>};
// Breakdown metrics are opt-in to avoid changing legacy defaults and query work.
function defaultMetrics(mode:ReportMode):ReportMetric[]{return mode==="cohort"?["created","open_now","terminal_now","created_by_day","stage_distribution"]:[...reportMetrics.flow];}
export function defaultReport(timezone:string,mode:ReportMode="cohort"):ReportConfig{return {version:1,mode,...analyticsMonth(timezone),process_id:null,metrics:defaultMetrics(mode)};}
export function reportConfigProblem(config:ReportConfig):string|null{
 if(config.version!==1||!Object.hasOwn(reportMetrics,config.mode))return "Версия или тип отчёта не поддерживаются.";
 const allowed:readonly string[]=reportMetrics[config.mode];
 if(!config.metrics.length||new Set(config.metrics).size!==config.metrics.length||config.metrics.some(k=>!allowed.includes(k)))return "Выберите уникальные показатели выбранного типа отчёта.";
 if(config.process_id!==null&&!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(config.process_id))return "Некорректный процесс.";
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
export function reportNameProblem(name:string):string|null{return !name.trim()||[...name.trim()].length>120||/[\u0000-\u001f\u007f-\u009f]/.test(name)?"Название отчёта: от 1 до 120 символов без управляющих символов.":null;}
export const listReports=()=>gateway<{items:SavedReport[]}>("crm_reports_list",{});
export const saveReport=(name:string,config:ReportConfig,report:SavedReport|null)=>gateway<SavedReport>("crm_report_save",{name:name.trim(),config,report_id:report?.id??null,revision:report?.revision??null});
export const archiveReport=(report:SavedReport,archived:boolean)=>gateway<SavedReport>("crm_report_archive_set",{report_id:report.id,revision:report.revision,archived});
export const listReportProcesses=(after:string|null=null)=>gateway<{items:ProcessOption[];next_after:string|null}>("crm_report_processes",{after});
export const runReport=(config:ReportConfig)=>gateway<ReportResult>("crm_report_run",{config});
