import { describe, expect, it, vi } from "vitest";
import { cloneProcessGraph, effectiveFieldAccess, fieldConditionProblems, transitionConditionProblems, transitionFeasibility, workflowFeasibilityWarnings, formLayoutProblems, pruneFormLayout, graphProblems, removeProcessStage, listProcessVersions, saveProcessDraft, publishProcessVersion, saveTransitionAccess, type ProcessGraph } from "@/lib/api/processes";
import { gateway } from "@/lib/local-client";

vi.mock("@/lib/local-client", () => ({gateway:vi.fn()}));

const graph:ProcessGraph = {
  stages:[
    {id:"a",name:"Начало",is_initial:true,is_terminal:false},
    {id:"b",name:"Проверка",is_initial:false,is_terminal:false},
    {id:"c",name:"Готово",is_initial:false,is_terminal:true},
  ],
  transitions:[
    {from_stage_id:"a",to_stage_id:"b",require_description:true,require_participant:false,require_confirmation:false,allowed_roles:["operator"]},
    {from_stage_id:"b",to_stage_id:"a",require_description:false,require_participant:false,require_confirmation:false,allowed_roles:["operator"]},
    {from_stage_id:"b",to_stage_id:"c",require_description:false,require_participant:true,require_confirmation:true,allowed_roles:["lead"]},
  ],
};
describe("Process graph editor model",()=>{
  it("accepts cycles with an exit",()=>expect(graphProblems(graph)).toEqual([]));
  it("rejects a cycle without an exit",()=>expect(graphProblems({...graph,transitions:graph.transitions.slice(0,2)})).not.toEqual([]));
  it("rejects unreachable stages and missing initial/terminal",()=>{
    expect(graphProblems({...graph,stages:[...graph.stages,{id:"d",name:"D",is_initial:false,is_terminal:false}]})).not.toEqual([]);
    expect(graphProblems({...graph,stages:graph.stages.map(s=>({...s,is_initial:false,is_terminal:false}))})).not.toEqual([]);
  });
  it("rejects edges leaving terminal, self edges and duplicate edges",()=>{
    const edge=graph.transitions[0]!;
    for(const bad of [{...edge,from_stage_id:"c"},{...edge,to_stage_id:"a"},edge])
      expect(graphProblems({...graph,transitions:[...graph.transitions,bad]})).not.toEqual([]);
  });
  it("deletes only edges referencing a removed stage",()=>{
    const next=removeProcessStage(graph,"c");
    expect(next.stages.map(s=>s.id)).toEqual(["a","b"]);
    expect(next.transitions).toEqual(graph.transitions.slice(0,2));
    expect(graph.stages).toHaveLength(3);
  });
  it("clones with fresh IDs, mapped edges and independent role selections",()=>{
    let n=0;
    const next=cloneProcessGraph(graph,()=>"new-"+(++n));
    expect(next.stages.map(s=>s.id)).toEqual(["new-1","new-2","new-3"]);
    expect(next.transitions.map(e=>[e.from_stage_id,e.to_stage_id])).toEqual([["new-1","new-2"],["new-2","new-1"],["new-2","new-3"]]);
    expect(graphProblems(next)).toEqual([]);
    next.transitions[0]!.allowed_roles.push("other");
    expect(graph.transitions[0]!.allowed_roles).toEqual(["operator"]);
  });
  it("validates and clones transition completion conditions",()=>{
    const configured:ProcessGraph={...graph,transitions:graph.transitions.map((e,i)=>i===0?{...e,completion_mode:"count",completion_count:2}:e)};
    expect(graphProblems(configured)).toEqual([]);
    const cloned=cloneProcessGraph(configured,()=>crypto.randomUUID());
    expect(cloned.transitions[0]).toMatchObject({completion_mode:"count",completion_count:2});
    for(const n of [null,0,101,1.5])expect(graphProblems({...configured,transitions:configured.transitions.map((e,i)=>i===0?{...e,completion_count:n}:e)})).not.toEqual([]);
  });
  it("clones field definitions without sharing mutable options or role selections",()=>{
    const original:ProcessGraph={...graph,fields:[{key:"channel",label:"Channel",kind:"select",options:[{id:"web",label:"Web"}],view_roles:["operator"],edit_roles:["operator"]}]};
    const copy=cloneProcessGraph(original,()=>crypto.randomUUID());
    expect(graphProblems(copy)).toEqual([]);
    expect(copy.fields?.[0]?.key).toBe("channel");
    copy.fields?.[0]?.options.push({id:"store",label:"Store"});
    expect(original.fields?.[0]?.options).toHaveLength(1);
    expect(graphProblems({...original,fields:[{...original.fields![0]!,edit_roles:["lead"]}]})).not.toEqual([]);
  });
  it("validates and clones required field conditions",()=>{
    const original:ProcessGraph={...graph,fields:[{key:"budget",label:"Budget",kind:"decimal",options:[],view_roles:["operator"],edit_roles:["operator"],required_at_create:true}],transitions:graph.transitions.map((e,i)=>i===0?{...e,required_field_keys:["budget"]}:e)};
    expect(graphProblems(original)).toEqual([]);
    const cloned=cloneProcessGraph(original);
    cloned.transitions[0]?.required_field_keys?.push("missing");
    expect(graphProblems(cloned)).not.toEqual([]);
    expect(original.transitions[0]?.required_field_keys).toEqual(["budget"]);
    expect(graphProblems({...original,fields:[]})).not.toEqual([]);
  });
  it("inherits and overrides stage field rights and remaps cloned stages",()=>{
    const original:ProcessGraph={...graph,fields:[{key:"budget",label:"Budget",kind:"decimal",options:[],view_roles:[],edit_roles:[],required_at_create:true,stage_access:[{stage_id:"a",role_slug:"operator",mode:"edit"},{stage_id:"b",role_slug:"operator",mode:"read"}]}]};
    const field=original.fields![0]!;
    expect(graphProblems(original)).toEqual([]);
    expect(effectiveFieldAccess(field,"a","operator")).toBe("edit");
    expect(effectiveFieldAccess(field,"b","operator")).toBe("read");
    expect(effectiveFieldAccess(field,"c","operator")).toBe("hidden");
    expect(effectiveFieldAccess({...field,view_roles:["lead"],edit_roles:["lead"]},"c","lead")).toBe("edit");
    let n=0;
    const clone=cloneProcessGraph(original,()=>"clone-"+(++n));
    expect(clone.fields?.[0]?.stage_access?.map(a=>a.stage_id)).toEqual(["clone-1","clone-2"]);
    expect(graphProblems(clone)).toEqual([]);
    clone.fields?.[0]?.stage_access?.splice(0,1);
    expect(graphProblems(clone)).not.toEqual([]);
    expect(field.stage_access).toHaveLength(2);
    expect(removeProcessStage(original,"b").fields?.[0]?.stage_access).toHaveLength(1);
    expect(graphProblems({...original,fields:[{...field,stage_access:[...field.stage_access!,field.stage_access![0]!]}]})).not.toEqual([]);
  });
  it("keeps form layout identity independent of cloned stage IDs and prunes deleted fields",()=>{
    const original:ProcessGraph={...graph,fields:[{key:"budget",label:"Budget",kind:"decimal",options:[],view_roles:[],edit_roles:[]}],form_layout:{detail:[{id:"tab",label:"Tab",sections:[{id:"sec",label:"Section",field_keys:["budget"]}]}]}};
    expect(formLayoutProblems(original.form_layout,original.fields!)).toEqual([]);
    const cloned=cloneProcessGraph(original);
    expect(cloned.form_layout).toEqual(original.form_layout);
    cloned.form_layout!.detail![0]!.sections[0]!.field_keys.push("missing");
    expect(graphProblems(cloned)).not.toEqual([]);
    expect(original.form_layout!.detail![0]!.sections[0]!.field_keys).toEqual(["budget"]);
    expect(pruneFormLayout(original.form_layout!,[]).detail![0]!.sections[0]!.field_keys).toEqual([]);
    expect(removeProcessStage(original,"b").form_layout).toEqual(original.form_layout);
  });
  it("validates typed predicates without floating-point rounding and clones their operands",()=>{
    const fields:NonNullable<ProcessGraph["fields"]>=[
      {key:"budget",label:"Budget",kind:"decimal",options:[],view_roles:[],edit_roles:[]},
      {key:"reviewed",label:"Reviewed",kind:"boolean",options:[],view_roles:[],edit_roles:[]},
      {key:"category",label:"Category",kind:"select",options:[{id:"a",label:"A"},{id:"b",label:"B"}],view_roles:[],edit_roles:[]},
      {key:"date",label:"Date",kind:"date",options:[],view_roles:[],edit_roles:[]},
    ];
    expect(fieldConditionProblems([{field_key:"budget",op:"between",value:"9007199254740993.125",upper:"9007199254740993.126"},{field_key:"reviewed",op:"eq",value:false}],fields)).toEqual([]);
    expect(fieldConditionProblems([{field_key:"budget",op:"between",value:"9007199254740993.125",upper:"9007199254740993.124"}],fields)).not.toEqual([]);
    expect(fieldConditionProblems([{field_key:"reviewed",op:"gt",value:false}],fields)).not.toEqual([]);
    expect(fieldConditionProblems([{field_key:"category",op:"in",value:["a","a"]}],fields)).not.toEqual([]);
    expect(fieldConditionProblems([{field_key:"date",op:"eq",value:"2027-02-29"}],fields)).not.toEqual([]);
    expect(fieldConditionProblems([{field_key:"budget",op:"absent",value:"0"}],fields)).not.toEqual([]);
    const original:ProcessGraph={...graph,fields,transitions:graph.transitions.map((e,i)=>i===0?{...e,field_conditions:[{field_key:"category",op:"in",value:["a"]}]}:e)};
    expect(graphProblems(original)).toEqual([]);
    const cloned=cloneProcessGraph(original);
    (cloned.transitions[0]!.field_conditions![0]!.value as string[]).push("b");
    expect(original.transitions[0]!.field_conditions![0]!.value).toEqual(["a"]);
    expect(graphProblems({...original,fields:fields.filter(f=>f.key!=="category")})).not.toEqual([]);
  });
  it("detects provable contradictions and only removes impossible edges from advisory reachability",()=>{
    const fields:NonNullable<ProcessGraph["fields"]>=[
      {key:"budget",label:"Budget",kind:"decimal",options:[],view_roles:[],edit_roles:[]},
      {key:"flag",label:"Flag",kind:"boolean",options:[],view_roles:[],edit_roles:[]},
      {key:"category",label:"Category",kind:"select",options:[{id:"a",label:"A"},{id:"b",label:"B"}],view_roles:[],edit_roles:[]},
    ];
    const edge:ProcessGraph["transitions"][number]={...graph.transitions[0]!,allowed_roles:["operator"],field_conditions:[{field_key:"budget",op:"gte",value:"9007199254740993.125"}],field_condition_groups:[
      [{field_key:"budget",op:"lt",value:"9007199254740993.125"}],
      [{field_key:"flag",op:"eq",value:false}],
    ]};
    expect(transitionConditionProblems(edge,fields)).toEqual([]);
    expect(transitionFeasibility(edge,fields).alternatives.map(a=>a.length)).toEqual([1,0]);
    expect(transitionFeasibility(edge,fields).impossible).toBe(false);
    const impossible={...edge,field_condition_groups:[edge.field_condition_groups![0]!]};
    expect(transitionFeasibility(impossible,fields).impossible).toBe(true);
    expect(transitionFeasibility({...edge,required_field_keys:["flag"],field_conditions:[{field_key:"flag",op:"absent"}]},fields).impossible).toBe(true);
    expect(transitionFeasibility({...edge,field_conditions:[],field_condition_groups:[[{field_key:"category",op:"in",value:["a"]},{field_key:"category",op:"eq",value:"b"}]]},fields).impossible).toBe(true);
    expect(transitionConditionProblems({...edge,field_condition_groups:[[]]},fields)).not.toEqual([]);
    const g:ProcessGraph={...graph,fields,transitions:graph.transitions.map((e,i)=>i===0?impossible:{...e,allowed_roles:["operator"]})};
    expect(workflowFeasibilityWarnings(g).length).toBeGreaterThan(0);
    const source:ProcessGraph={...g,transitions:[{...edge,field_condition_groups:[[{field_key:"category",op:"in",value:["a"]}]]}]};
    const copy=cloneProcessGraph(source);
    (copy.transitions[0]!.field_condition_groups![0]![0]!.value as string[]).push("b");
    expect(copy.transitions[0]!.field_condition_groups![0]![0]!.value).toEqual(["a","b"]);
    expect(source.transitions[0]!.field_condition_groups![0]![0]!.value).toEqual(["a"]);
  });
  it("uses explicit RPC operations and preserves decimal revisions",async()=>{
    const revision="9007199254740993";
    await listProcessVersions(50);
    expect(gateway).toHaveBeenLastCalledWith("crm_process_editor_list",{limit:50,offset:50});
    await saveProcessDraft({configuration_revision:revision,process_id:null,version_id:null,name:"Новый процесс",graph});
    expect(gateway).toHaveBeenLastCalledWith("crm_process_draft_save",{configuration_revision:revision,process_id:null,version_id:null,name:"Новый процесс",graph});
    await publishProcessVersion("version-id",revision);
    expect(gateway).toHaveBeenLastCalledWith("crm_process_publish",{version_id:"version-id",configuration_revision:revision});
    const edge=graph.transitions[0]!;
    await saveTransitionAccess("version-id",revision,edge,[]);
    expect(gateway).toHaveBeenLastCalledWith("crm_transition_access_set",{version_id:"version-id",configuration_revision:revision,from_stage_id:"a",to_stage_id:"b",allowed_roles:[]});
    await saveTransitionAccess("version-id",revision,edge,["operator"]);
    expect(gateway).toHaveBeenLastCalledWith("crm_transition_access_set",{version_id:"version-id",configuration_revision:revision,from_stage_id:"a",to_stage_id:"b",allowed_roles:["operator"]});
  });
});
