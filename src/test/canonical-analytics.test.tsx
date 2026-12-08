// @vitest-environment jsdom
import {cleanup,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {analyticsPeriodProblem,analyticsMonth,getAnalyticsOverview,getModuleAvailability,setAnalyticsEnabled,type AnalyticsOverview} from "@/lib/api/canonical-analytics";
import {AnalyticsResults} from "@/routes/_app.canonical-analytics";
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
  const data:AnalyticsOverview={timezone:"UTC",from:"2026-01-01",until:"2026-01-02",as_of:"2026-01-03T00:00:00Z",created:"9007199254740993",open_now:"9007199254740993",terminal_now:"0",created_by_day:[{day:"2026-01-01",count:"9007199254740993"}],stage_distribution:[{process_id:"p",process_name:"Synthetic process",version_id:"v",version_no:2,stage_id:"s",stage_name:"Custom stage",terminal:false,count:"9007199254740993"}]};
  render(<AnalyticsResults data={data}/>);
  expect(screen.getByText("На конечных этапах сейчас")).toBeInTheDocument();
  expect(screen.getByText("Synthetic process · v2")).toBeInTheDocument();
  expect(screen.getByText("Custom stage")).toBeInTheDocument();
  expect(screen.getAllByText("9007199254740993")).toHaveLength(4);
 });
});
