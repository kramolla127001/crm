// @vitest-environment jsdom
import {cleanup,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {analyticsPeriodProblem,analyticsMonth,getAnalyticsOverview,getModuleAvailability,setAnalyticsEnabled,type AnalyticsOverview,type FlowAnalytics} from "@/lib/api/canonical-analytics";
import {AnalyticsResults,FlowResults} from "@/routes/_app.canonical-analytics";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
vi.mock("@tanstack/react-router",()=>({createFileRoute:()=> (options:unknown)=>options,Link:()=>null}));
vi.mock("@/hooks/use-auth",()=>({useMe:vi.fn()}));
vi.mock("@/components/common",()=>({PageHeader:()=>null,LoadingState:()=>null,ErrorState:()=>null}));
afterEach(cleanup);
describe("canonical cohort analytics",()=>{
 it("validates calendar dates, exclusive end and 366-day cap",()=>{
  expect(analyticsPeriodProblem("2028-02-29","2028-03-01")).toBeNull();
  expect(analyticsPeriodProblem("2027-02-29","2027-03-01")).not.toBeNull();
  expect(analyticsPeriodProblem("2026-01-01","2026-01-01")).not.toBeNull();
  expect(analyticsPeriodProblem("2026-01-01","2028-01-01")).not.toBeNull();
  expect(analyticsMonth("Europe/Amsterdam",new Date("2026-01-31T23:30:00Z"))).toEqual({from:"2026-02-01",until:"2026-03-01"});
 });
 it("sends a fixed analytics query and module revision without caller scope",async()=>{
  await getAnalyticsOverview("2026-01-01","2026-02-01");
  expect(gateway).toHaveBeenLastCalledWith("crm_analytics_overview",{from:"2026-01-01",until:"2026-02-01",process_id:null});
  await getModuleAvailability();expect(gateway).toHaveBeenLastCalledWith("crm_module_availability_get",{});
  await setAnalyticsEnabled(false,"9007199254740993");expect(gateway).toHaveBeenLastCalledWith("crm_module_admin_set",{module_key:"canonical_analytics",enabled:false,configuration_revision:"9007199254740993"});
 });
 it("renders current cohort states, versioned stage names and exact integer counts",()=>{
  const data:AnalyticsOverview={timezone:"UTC",from:"2026-01-01",until:"2026-01-02",as_of:"2026-01-03T00:00:00Z",created:"9007199254740993",open_now:"9007199254740993",terminal_now:"0",created_by_day:[{day:"2026-01-01",count:"9007199254740993"}],stage_distribution:[{process_id:"p",process_name:"Synthetic board",board_id:"b",column_id:"c",configuration_from:"2026-01-01T00:00:00Z",version_id:"v",version_no:2,stage_id:"s",stage_name:"Custom stage",terminal:false,count:"9007199254740993"}]};
  render(<AnalyticsResults data={data}/>);
  expect(screen.getByText("На конечных этапах сейчас")).toBeInTheDocument();
  expect(screen.getByText("Synthetic board")).toBeInTheDocument();
  expect(screen.getByText("Custom stage")).toBeInTheDocument();
  expect(screen.getAllByText("9007199254740993")).toHaveLength(4);
 });
});

it("separates working and calendar durations and exposes unclassified outcomes",()=>{
 const mode={terminals:"1",lead_measured:"1",cycle_measured:"0",lead_mean_seconds:"3600",lead_median_seconds:"3600",cycle_mean_seconds:null,cycle_median_seconds:null,process_sla_measured:"1",process_sla_breached:"0"};
 const data:FlowAnalytics={timezone:"UTC",from:"2026-01-05",until:"2026-01-06",as_of:"2026-01-06T00:00:00Z",transitions:"2",terminal_entries:"2",outcomes:{success:"1",failure:"0",cancelled:"0",other:"0",unclassified:"1"},duration_by_mode:[{...mode,time_mode:"calendar"},{...mode,time_mode:"working"}],excluded_incomplete_requests:"0",stage_visits:[]};
 render(<FlowResults data={data}/>);
 expect(screen.getByText("Календарное время")).toBeInTheDocument();
 expect(screen.getByText("Рабочее время")).toBeInTheDocument();
 expect(screen.getByText("Не классифицировано")).toBeInTheDocument();
 expect(screen.getAllByText(/Cycle Time: 0 \/ 1/)).toHaveLength(2);
});
