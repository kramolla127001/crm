import {gateway} from "../local-client";
import {reportConfigProblem,reportNameProblem,type ReportConfig,type ReportPeriod,type ReportResult,type ReportMetric,type DrilldownBucket,type DrilldownPage} from "./analytics-reports";
export type LibraryKind="report"|"dashboard";
export type AudienceMode="personal"|"all"|"selected";
export type AudienceGroup="roles"|"teams"|"departments";
export type AnalyticsAudience={mode:AudienceMode;roles:string[];teams:string[];departments:string[]};
export type DashboardTile={id:string;title:string;width:"half"|"full";config:ReportConfig};
export type DashboardDefinition={version:1;tiles:DashboardTile[]};
export type LibraryDefinition=ReportConfig|DashboardDefinition;
export type LibraryItem={id:string;kind:LibraryKind;name:string;definition:LibraryDefinition;shared:boolean;archived:boolean;revision:string;owned:boolean;audience:AnalyticsAudience|null};
export type LibraryPage={items:LibraryItem[];next_after:string|null;can_publish_reports:boolean;can_publish_dashboards:boolean};
export type AudienceOptions=Record<AudienceGroup,{id:string;name:string}[]>;
export const audienceGroups=["roles","teams","departments"] as const;
export const personalAudience=():AnalyticsAudience=>({mode:"personal",roles:[],teams:[],departments:[]});
export function changeAudienceMode(a:AnalyticsAudience,mode:AudienceMode):AnalyticsAudience{return mode==="selected"?{...a,mode}: {...personalAudience(),mode};}
export function audienceProblem(a:AnalyticsAudience):string|null{
 const total=audienceGroups.reduce((n,k)=>n+a[k].length,0);
 if(total>50||audienceGroups.some(k=>new Set(a[k]).size!==a[k].length)||(a.mode==="selected")!==(total>0))return "Выберите до 50 уникальных элементов аудитории; для личного или общего доступа списки должны быть пустыми.";
 return null;
}
export function isDashboard(d:LibraryDefinition):d is DashboardDefinition{return "tiles" in d;}
export function definitionProblem(kind:LibraryKind,d:LibraryDefinition):string|null{
 if(kind==="report")return isDashboard(d)?"Выберите конфигурацию отчёта.":reportConfigProblem(d);
 if(!isDashboard(d)||d.version!==1||d.tiles.length<1||d.tiles.length>6||new Set(d.tiles.map(t=>t.id)).size!==d.tiles.length)return "Добавьте от 1 до 6 блоков с уникальными идентификаторами.";
 for(const t of d.tiles){if(reportNameProblem(t.title)||t.title!==t.title.trim()||!/^[A-Za-z0-9_-]{1,64}$/.test(t.id)||!["half","full"].includes(t.width)||reportConfigProblem(t.config))return "Проверьте название и параметры блока.";}
 return null;
}
export function copyReportConfig(c:ReportConfig):ReportConfig{return {...c,metrics:[...c.metrics]};}
export function copyLibraryDefinition(d:LibraryDefinition):LibraryDefinition{return isDashboard(d)?{version:1,tiles:d.tiles.map(t=>({...t,config:copyReportConfig(t.config)}))}:copyReportConfig(d);}
export function moveDashboardTile(d:DashboardDefinition,id:string,step:-1|1):DashboardDefinition{
 const tiles=[...d.tiles],i=tiles.findIndex(t=>t.id===id),j=i+step;
 if(i<0||j<0||j>=tiles.length)return d;
 [tiles[i],tiles[j]]=[tiles[j]!,tiles[i]!];return {...d,tiles};
}
export const listAnalyticsLibrary=(after:string|null=null)=>gateway<LibraryPage>("crm_analytics_library_list",{after});
export const getAudienceOptions=(kind:LibraryKind)=>gateway<AudienceOptions>("crm_analytics_audience_options",{kind});
export const saveLibraryItem=(kind:LibraryKind,name:string,definition:LibraryDefinition,audience:AnalyticsAudience,item:LibraryItem|null)=>gateway<LibraryItem>("crm_analytics_library_save",{id:item?.id??null,revision:item?.revision??null,kind,name:name.trim(),definition,audience});
export const archiveLibraryItem=(item:LibraryItem,archived:boolean)=>gateway<LibraryItem>("crm_analytics_library_archive",{id:item.id,revision:item.revision,archived});
export type DashboardFilters={period?:ReportPeriod;from?:string;until?:string;process_id?:string};
export function dashboardProcessConflict(config:ReportConfig,filters:DashboardFilters):boolean{return !!filters.process_id&&config.process_id!==null&&config.process_id!==filters.process_id;}
export const runLibraryItem=(item:LibraryItem,tile:string|null=null,filters:DashboardFilters={})=>gateway<{config:ReportConfig;result:ReportResult}>("crm_analytics_library_run",{id:item.id,revision:item.revision,tile,...(Object.keys(filters).length?{filters}:{})});

export const runLibraryDrilldown=(item:LibraryItem,tile:string|null,filters:DashboardFilters,result:Pick<ReportResult,"from"|"until"|"timezone">,metric:ReportMetric,bucket:DrilldownBucket,after:string|null=null)=>gateway<DrilldownPage>("crm_analytics_library_drilldown",{id:item.id,revision:item.revision,tile,...(Object.keys(filters).length?{filters}:{}),from:result.from,until:result.until,timezone:result.timezone,metric,bucket,after});
