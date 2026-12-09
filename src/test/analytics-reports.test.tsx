// @vitest-environment jsdom
import {cleanup,render,screen} from "@testing-library/react";
import {afterEach,describe,expect,it,vi} from "vitest";
import {ReportResults} from "@/components/analytics/report-builder";
import {defaultReport,reportConfigProblem,reportNameProblem,reportPeriodLabel,moveReportMetric,switchReportMode,saveReport,archiveReport,listReportProcesses,runReport,type ReportConfig,type ReportResult,type SavedReport} from "@/lib/api/analytics-reports";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
vi.mock("@/components/common",()=>({ErrorState:()=>null,LoadingState:()=>null}));
afterEach(cleanup);
const cfg:ReportConfig={version:1,mode:"cohort",from:"2026-01-01",until:"2026-02-01",process_id:null,metrics:["created","created_by_day"]};
describe("personal analytics reports",()=>{
 it("validates the metric allowlist, period, unique ordered selection and filter shape",()=>{
  expect(reportConfigProblem(cfg)).toBeNull();
  expect(reportConfigProblem({...cfg,metrics:["created","created"]})).not.toBeNull();
  expect(reportConfigProblem({...cfg,metrics:["process_sla"]})).not.toBeNull();
  expect(reportConfigProblem({...cfg,metrics:[]})).not.toBeNull();
  expect(reportConfigProblem({...cfg,process_id:"invalid"})).not.toBeNull();
  expect(reportConfigProblem({...cfg,until:"2026-01-01"})).not.toBeNull();
  expect(reportConfigProblem({...cfg,period:"last_7_days"})).toBeNull();
  expect(reportConfigProblem({...cfg,period:"invalid" as NonNullable<ReportConfig["period"]>})).not.toBeNull();
  expect(reportPeriodLabel({...cfg,period:"previous_month"})).toBe("Предыдущий месяц");
  expect(reportPeriodLabel(cfg)).toContain("2026-01-01");
  expect(reportNameProblem(" ")).not.toBeNull();
  expect(reportNameProblem("Monthly report")).toBeNull();
  expect(defaultReport("UTC").metrics).toContain("created");
  expect(defaultReport("UTC").metrics).not.toContain("by_team");
  expect(reportConfigProblem({...cfg,metrics:["by_process","by_department","by_team"]})).toBeNull();
  expect(reportConfigProblem({...cfg,mode:"flow",metrics:["by_team"]})).not.toBeNull();
  expect(switchReportMode(cfg,"flow").metrics).toContain("process_sla");
  expect(switchReportMode(cfg,"flow").metrics).not.toContain("created");
  expect(moveReportMetric(cfg,"created",1).metrics).toEqual(["created_by_day","created"]);
  expect(cfg.metrics).toEqual(["created","created_by_day"]);
 });
 it("sends explicit report config and revision, no caller owner or scope",async()=>{
  const existing:SavedReport={id:"report",name:"Monthly",config:cfg,archived:false,revision:"9007199254740993",updated_at:"2026-01-01T00:00:00Z"};
  await saveReport(" Monthly ",cfg,null);
  expect(gateway).toHaveBeenLastCalledWith("crm_report_save",{name:"Monthly",config:cfg,report_id:null,revision:null});
  await saveReport("Monthly",cfg,existing);
  expect(gateway).toHaveBeenLastCalledWith("crm_report_save",{name:"Monthly",config:cfg,report_id:"report",revision:"9007199254740993"});
  await archiveReport(existing,true);
  expect(gateway).toHaveBeenLastCalledWith("crm_report_archive_set",{report_id:"report",revision:"9007199254740993",archived:true});
  await listReportProcesses();
  expect(gateway).toHaveBeenLastCalledWith("crm_report_processes",{after:null});
  await runReport(cfg);
  expect(gateway).toHaveBeenLastCalledWith("crm_report_run",{config:cfg});
  const relative={...cfg,period:"last_30_days"} as const;
  await runReport(relative);
  expect(gateway).toHaveBeenLastCalledWith("crm_report_run",{config:relative});
 });
 it("renders selected metrics in requested order without coercing exact counts",()=>{
  const config={...cfg,metrics:["created_by_day","created"] as ReportConfig["metrics"]};
  const data:ReportResult={from:cfg.from,until:cfg.until,timezone:"UTC",as_of:"2026-02-01T00:00:00Z",excluded_incomplete_requests:"0",metrics:{created:"9007199254740993",created_by_day:[{day:"2026-01-01",count:"9007199254740993"}],open_now:"7"}};
  render(<ReportResults config={config} data={data}/>);
  expect(screen.getAllByRole("heading",{level:3}).map(h=>h.textContent)).toEqual(["Создание по дням","Создано за период"]);
  expect(screen.getAllByText("9007199254740993")).toHaveLength(2);
  expect(screen.queryByText("Незавершённые сейчас")).not.toBeInTheDocument();
 });
 it("renders organizational buckets without merging unassigned and missing names",()=>{
  const config:ReportConfig={...cfg,metrics:["by_team"]};
  const data:ReportResult={from:cfg.from,until:cfg.until,timezone:"UTC",as_of:"2026-02-01T00:00:00Z",excluded_incomplete_requests:"0",metrics:{by_team:[{group_id:"team",group_name:"Team A",department_name:"Dept A",created:"9007199254740993",open_now:"1",terminal_now:"9007199254740992"},{group_id:null,group_name:null,department_name:null,created:"1",open_now:"1",terminal_now:"0"},{group_id:"missing",group_name:null,department_name:null,created:"1",open_now:"0",terminal_now:"1"}]}};
  render(<ReportResults config={config} data={data}/>);
  expect(screen.getByText("Team A")).toBeInTheDocument();
  expect(screen.getByText("Dept A")).toBeInTheDocument();
  expect(screen.getByText("Не указано")).toBeInTheDocument();
  expect(screen.getByText("Недоступное название")).toBeInTheDocument();
  expect(screen.getByText("9007199254740993")).toBeInTheDocument();
 });
 it("shows measured SLA separately and preserves missing durations",()=>{
  const config:ReportConfig={...cfg,mode:"flow",metrics:["process_sla","stage_visits"]};
  const data:ReportResult={from:cfg.from,until:cfg.until,timezone:"UTC",as_of:"2026-02-01T00:00:00Z",excluded_incomplete_requests:"2",metrics:{process_sla:[{time_mode:"working",measured:"3",breached:"1"}],stage_visits:[{process_name:"P",version_no:1,stage_name:"Work",time_mode:"working",visits:"3",measured_visits:"0",total_seconds:null,mean_seconds:null,median_seconds:null}]}};
  render(<ReportResults config={config} data={data}/>);
  expect(screen.getByText("Исключено заявок с неполной историей: 2.")).toBeInTheDocument();
  expect(screen.getAllByText("Рабочее время")).toHaveLength(2);
  expect(screen.getAllByText("—")).toHaveLength(3);
  expect(screen.getByRole("columnheader",{name:"SLA превышено"})).toBeInTheDocument();
 });
});
