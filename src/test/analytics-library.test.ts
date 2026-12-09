import {describe,expect,it,vi} from "vitest";
import {dashboardProcessConflict,personalAudience,audienceProblem,changeAudienceMode,copyLibraryDefinition,isDashboard,definitionProblem,moveDashboardTile,listAnalyticsLibrary,getAudienceOptions,saveLibraryItem,archiveLibraryItem,runLibraryItem,runLibraryDrilldown,type DashboardDefinition,type LibraryItem} from "@/lib/api/analytics-library";
import {operationScopeLabel} from "@/lib/api/role-admin";
import type {ReportConfig} from "@/lib/api/analytics-reports";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const cfg:ReportConfig={version:1,mode:"cohort",from:"2026-01-01",until:"2026-02-01",process_id:null,metrics:["created"]};
const dashboard:DashboardDefinition={version:1,tiles:[{id:"a",title:"A",width:"half",config:cfg},{id:"b",title:"B",width:"full",config:cfg}]};
describe("analytics library",()=>{
 it("validates exclusive audience mode and bounded unique membership",()=>{
  const selected={...personalAudience(),mode:"selected" as const,roles:["reader"]};
  expect(audienceProblem(selected)).toBeNull();
  expect(audienceProblem({...selected,roles:[]})).not.toBeNull();
  expect(audienceProblem({...selected,roles:["reader","reader"]})).not.toBeNull();
  expect(audienceProblem({...selected,mode:"all"})).not.toBeNull();
  expect(audienceProblem({...selected,roles:Array.from({length:51},(_,i)=>String(i))})).not.toBeNull();
  expect(changeAudienceMode(selected,"personal")).toEqual(personalAudience());
  expect(changeAudienceMode(selected,"all")).toEqual({...personalAudience(),mode:"all"});
 });
 it("validates tiles, preserves unique identities and copies embedded report configuration",()=>{
  expect(definitionProblem("report",cfg)).toBeNull();
  expect(definitionProblem("dashboard",dashboard)).toBeNull();
  expect(definitionProblem("dashboard",{version:1,tiles:[]})).not.toBeNull();
  expect(definitionProblem("dashboard",{version:1,tiles:[dashboard.tiles[0]!,dashboard.tiles[0]!]})).not.toBeNull();
  expect(definitionProblem("report",dashboard)).not.toBeNull();
  expect(definitionProblem("dashboard",{version:1,tiles:[{...dashboard.tiles[0]!,config:{...cfg,metrics:[]}}]})).not.toBeNull();
  const copy=copyLibraryDefinition(dashboard);
  if(!isDashboard(copy))throw Error("Expected dashboard");
  copy.tiles[0]!.config.metrics.push("open_now");
  expect(dashboard.tiles[0]!.config.metrics).toEqual(["created"]);
  expect(moveDashboardTile(dashboard,"b",-1).tiles.map(t=>t.id)).toEqual(["b","a"]);
  expect(dashboard.tiles.map(t=>t.id)).toEqual(["a","b"]);
 });
 it("uses fixed RPCs with a revision and tile identifier, not actor or viewer scope",async()=>{
  const item:LibraryItem={id:"library",kind:"dashboard",name:"Example",definition:dashboard,shared:true,archived:false,revision:"9007199254740993",owned:true,audience:{...personalAudience(),mode:"all"}};
  await listAnalyticsLibrary();expect(gateway).toHaveBeenLastCalledWith("crm_analytics_library_list",{after:null});
  await getAudienceOptions("dashboard");expect(gateway).toHaveBeenLastCalledWith("crm_analytics_audience_options",{kind:"dashboard"});
  await saveLibraryItem("dashboard"," Example ",dashboard,item.audience!,item);
  expect(gateway).toHaveBeenLastCalledWith("crm_analytics_library_save",{id:"library",revision:"9007199254740993",kind:"dashboard",name:"Example",definition:dashboard,audience:item.audience});
  await runLibraryItem(item,"a");expect(gateway).toHaveBeenLastCalledWith("crm_analytics_library_run",{id:"library",revision:"9007199254740993",tile:"a"});
  const filters={period:"last_7_days" as const,process_id:"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"};
  await runLibraryItem(item,"a",filters);expect(gateway).toHaveBeenLastCalledWith("crm_analytics_library_run",{id:"library",revision:"9007199254740993",tile:"a",filters});
  await runLibraryDrilldown(item,"a",filters,{from:"2026-01-01",until:"2026-01-08",timezone:"UTC"},"created",{});
  expect(gateway).toHaveBeenLastCalledWith("crm_analytics_library_drilldown",{id:"library",revision:"9007199254740993",tile:"a",filters,from:"2026-01-01",until:"2026-01-08",timezone:"UTC",metric:"created",bucket:{},after:null});
  expect(dashboardProcessConflict(cfg,filters)).toBe(false);
  expect(dashboardProcessConflict({...cfg,process_id:filters.process_id},filters)).toBe(false);
  expect(dashboardProcessConflict({...cfg,process_id:"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"},filters)).toBe(true);
  expect(cfg.process_id).toBeNull();
  await archiveLibraryItem(item,true);expect(gateway).toHaveBeenLastCalledWith("crm_analytics_library_archive",{id:"library",revision:"9007199254740993",archived:true});
 });
 it("distinguishes publication capability from request scope",()=>{
  expect(operationScopeLabel("analytics.publish_reports","all")).toBe("Право публикации");
  expect(operationScopeLabel("analytics.publish_dashboards","all")).toBe("Право публикации");
  expect(operationScopeLabel("analytics.canonical_view","all")).toBe("Все заявки");
 });
});
