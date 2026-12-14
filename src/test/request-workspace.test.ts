import {describe,it,expect,vi} from "vitest";
import {requestRouteSearch,listRequests,listCreationOptions,getRequest,createRequest,createConfiguredRequest,editRequestDescription,transitionRequest,optionKey,optionLabel,blockedReason,type CreateOption} from "@/lib/api/requests";
import {gateway} from "@/lib/local-client";
import {boardCreationOptions,boardCreationMatches,listActiveBoards,resolveActiveBoard,directBoardDrop,type BoardMoveSource,type BoardMoveOptions} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const option:CreateOption={process_id:"p",process_name:"Process",department_id:"d",department_name:"Department",team_id:"t",team_name:"Team"};
describe("canonical request workspace",()=>{
 it("counts active accessible boards across pages and validates saved preferences",async()=>{
  const a={id:"a",name:"A",active:true},b={id:"b",name:"B",active:true},inactive={id:"x",name:"X",active:false};
  const load=vi.fn(async(offset:number)=>offset===0?{items:[inactive,a],next_offset:50}:{items:[a,b],next_offset:null});
  const boards=await listActiveBoards(load);
  expect(boards).toEqual([a,b]);
  expect(load.mock.calls).toEqual([[0],[50]]);
  expect(resolveActiveBoard(boards,"b")).toBe("b");
  expect(resolveActiveBoard(boards,"revoked")).toBe("a");
  expect(resolveActiveBoard([inactive,b],"x")).toBe("b");
  expect(resolveActiveBoard([inactive],null)).toBeNull();
  expect(resolveActiveBoard([],null)).toBeNull();
  await expect(listActiveBoards(async()=>({items:[],next_offset:0}))).rejects.toThrow("пагинация");
 });
 it("limits board creation to the current allowed process and version, failing closed for older projections",()=>{
  const other={...option,process_id:"other"};
  const contexts=[{process_id:"p",version_id:"v2"}];
  expect(boardCreationOptions([option,other],contexts)).toEqual([option]);
  expect(boardCreationOptions([option],undefined)).toEqual([]);
  expect(boardCreationMatches(contexts,"p","v2")).toBe(true);
  expect(boardCreationMatches(contexts,"p","v1")).toBe(false);
  expect(boardCreationMatches(contexts,"other","v2")).toBe(false);
  expect(boardCreationMatches(undefined,"p","v2")).toBe(false);
 });
 it("uses a distinct fail-closed board creation operation and preserves the original general API",async()=>{
  const payload={operation_id:"op",process_id:"p",department_id:"d",team_id:"t",title:"Title",description:"Text",employee_ids:[],wip_reason:null,version_id:"v",initial_values:{}};
  await createConfiguredRequest(option,"Title","Text","op",[],null,"v",{});
  expect(gateway).toHaveBeenLastCalledWith("crm_request_create_configured",payload);
  await createConfiguredRequest(option,"Title","Text","op",[],null,"v",{},"board");
  expect(gateway).toHaveBeenLastCalledWith("crm_board_request_create_configured",{...payload,board_id:"board"});
 });
 it("keeps context selections distinct",()=>{
  expect(optionKey(option)).not.toBe(optionKey({...option,team_id:null}));
  expect(optionLabel(option)).toBe("Process / Department / Team");
  expect(blockedReason("participant")).not.toBeNull();
  expect(blockedReason(null)).toBeNull();
 });
 it("accepts only a single canonical request UUID from a deep link",()=>{
  const id="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
  expect(requestRouteSearch({request:id})).toEqual({request:id});
  expect(requestRouteSearch({request:id.toUpperCase(),role:"admin"})).toEqual({request:id});
  for(const request of [undefined,null,42,"",["a",id],{id},id+"/edit",id+"?role=admin"," "+id]){
   expect(requestRouteSearch({request})).toEqual({});
  }
  expect(requestRouteSearch({})).toEqual({});
 });
 it("preserves the selected view and request independently without trusting arbitrary URL state",()=>{
  const id="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
  expect(requestRouteSearch({view:"table",request:id})).toEqual({view:"table",request:id});
  expect(requestRouteSearch({view:"kanban",request:id.toUpperCase()})).toEqual({view:"kanban",request:id});
  expect(requestRouteSearch({view:"kanban",request:"invalid"})).toEqual({view:"kanban"});
  for(const view of ["canvas","admin","",["kanban"],null,1])expect(requestRouteSearch({view,request:id})).toEqual({request:id});
 });
 it("sends explicit read and write operations with decimal revisions",async()=>{
  const revision="9007199254740993";
  await listRequests(revision);expect(gateway).toHaveBeenLastCalledWith("crm_request_list",{limit:50,before:revision});
  await listCreationOptions(100);expect(gateway).toHaveBeenLastCalledWith("crm_request_create_options",{limit:100,offset:100});
  await getRequest("q");expect(gateway).toHaveBeenLastCalledWith("crm_request_detail",{request_id:"q"});
  await createRequest(option,"Title","Text","operation-1");expect(gateway).toHaveBeenLastCalledWith("crm_request_create",{operation_id:"operation-1",process_id:"p",department_id:"d",team_id:"t",title:"Title",description:"Text"});
  await editRequestDescription("q",revision,"Ready");expect(gateway).toHaveBeenLastCalledWith("crm_request_edit_description",{request_id:"q",revision,description:"Ready"});
  await transitionRequest("q",revision,"end",true);expect(gateway).toHaveBeenLastCalledWith("crm_request_transition",{request_id:"q",revision,to_stage_id:"end",confirmed:true});
 });
});

describe("direct board drop",()=>{
 const source:BoardMoveSource={board_id:"b",request_id:"q",source_column_id:"from",revision:"9"};
 const choice={direct_allowed:true,column_id:"to",column_name:"Next",to_stage_id:"s",name:"Next",require_confirmation:false,responsible_required:false,blocked_reason:null};
 const options:BoardMoveOptions={access_revision:"17",request_id:"q",source_column_id:"from",revision:"9",choices:[choice]};
 it("uses the exact source revision and one unblocked immediate target",()=>{
  expect(directBoardDrop(options,source,"to")).toEqual({...source,target_column_id:"to",to_stage_id:"s",confirmed:false});
  expect(directBoardDrop(options,source,"from")).toBeNull();
  expect(directBoardDrop(options,source,"absent")).toBeNull();
  expect(directBoardDrop(undefined,source,"to")).toBeNull();
  expect(directBoardDrop({...options,revision:"8"},source,"to")).toBeNull();
  expect(directBoardDrop({...options,request_id:"other"},source,"to")).toBeNull();
 });
 it("does not bypass conditions, confirmation, responsibility or ambiguity",()=>{
  for(const choices of [[{...choice,direct_allowed:false}],[{...choice,blocked_reason:"fields" as const}],[{...choice,require_confirmation:true}],[{...choice,responsible_required:true}],[choice,{...choice,to_stage_id:"s2"}]]){
   expect(directBoardDrop({...options,choices},source,"to")).toBeNull();
  }
 });
});
