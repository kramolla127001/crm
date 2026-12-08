import {describe,expect,it} from "vitest";
import {defaultWorkCalendar,policyProblems,remapAnalyticsPolicy,pruneAnalyticsPolicy,type AnalyticsPolicy} from "@/lib/analytics-policy";
import {cloneProcessGraph,removeProcessStage,type ProcessGraph} from "@/lib/api/processes";
const stages=[{id:"a",name:"Start",is_initial:true,is_terminal:false},{id:"b",name:"Finish",is_initial:false,is_terminal:true}];
const policy:AnalyticsPolicy={time_mode:"working",calendar:defaultWorkCalendar(),cycle_start_stage_id:"a",outcomes:{b:"success"},process_sla_minutes:60,stage_sla_minutes:{a:30}};
describe("versioned analytics policy",()=>{
 it("validates working calendar, outcome classification and nullable targets",()=>{
  expect(policyProblems(policy,stages)).toEqual([]);
  expect(policyProblems({...policy,calendar:{...policy.calendar!,week:{"1":[[540,720],[700,800]]}}},stages)).not.toHaveLength(0);
  expect(policyProblems({...policy,outcomes:{a:"success"}},stages)).not.toHaveLength(0);
  expect(policyProblems({...policy,cycle_start_stage_id:"b"},stages)).not.toHaveLength(0);
  expect(policyProblems({...policy,process_sla_minutes:0},stages)).not.toHaveLength(0);
  expect(policyProblems({},stages)).toEqual([]);
 });
 it("clones calendars and remaps stage IDs rather than copying source version IDs",()=>{
  const graph:ProcessGraph={stages,transitions:[],analytics_policy:policy};
  const ids=["new-a","new-b"];let i=0;
  const copy=cloneProcessGraph(graph,()=>ids[i++]!);
  expect(copy.analytics_policy?.cycle_start_stage_id).toBe("new-a");
  expect(copy.analytics_policy?.outcomes).toEqual({"new-b":"success"});
  expect(copy.analytics_policy?.stage_sla_minutes).toEqual({"new-a":30});
  copy.analytics_policy!.calendar!.week["1"]![0]![0]=600;
  expect(policy.calendar!.week["1"]![0]![0]).toBe(540);
  expect(remapAnalyticsPolicy(policy,new Map()).cycle_start_stage_id).toBeNull();
 });
 it("prunes invalid references when stages are removed or change terminal status",()=>{
  const graph:ProcessGraph={stages,transitions:[],analytics_policy:policy};
  expect(removeProcessStage(graph,"a").analytics_policy?.stage_sla_minutes).toEqual({});
  expect(removeProcessStage(graph,"a").analytics_policy?.cycle_start_stage_id).toBeNull();
  expect(pruneAnalyticsPolicy(policy,[{id:"a",is_terminal:true},{id:"b",is_terminal:false}]).outcomes).toEqual({});
 });
});
