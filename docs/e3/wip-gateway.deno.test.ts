// Isolated HTTP response contract; no real sessions, secrets, or network.
import { handleWipRoute,type WipRpc } from "../../supabase/functions/crm-gateway/wip-routes.ts";
const token="a".repeat(64);
const id="00000000-0000-4000-8000-000000000001";
const stage="00000000-0000-4000-8000-000000000002";
const employee="00000000-0000-4000-8000-000000000003";
const rev="9007199254740993";
type Call={name:string;params:Record<string,unknown>};
function eq(actual:unknown,expected:unknown){
 const stable=(v:unknown):unknown=>Array.isArray(v)?v.map(stable):v!==null&&typeof v==="object"?Object.fromEntries(Object.entries(v).sort(([a],[b])=>a.localeCompare(b)).map(([k,x])=>[k,stable(x)])):v;
 if(JSON.stringify(stable(actual))!==JSON.stringify(stable(expected)))throw new Error("Contract assertion failed: "+JSON.stringify({actual,expected}));
}
function fixture(error:{code?:string;message?:string;details?:string}|null=null){
 const calls:Call[]=[];
 const rpc:WipRpc=(name,params)=>{calls.push({name,params});return Promise.resolve({data:{revision:rev},error});};
 return {calls,rpc};
}
async function request(op:string,data:unknown,rpc:WipRpc,session=token){
 const response=await handleWipRoute(op,data,session,rpc);
 if(!response)throw new Error("Recognized operation fell through");
 eq(response.headers.get("cache-control"),"no-store");
 return {status:response.status,body:await response.json()};
}
const rule={rule_id:null,process_id:id,name:"Capacity",capacity:3,active:false,stage_ids:[stage],configuration_revision:rev};
const transition={request_id:id,revision:rev,to_stage_id:stage,confirmed:true};
const board={board_id:id,source_column_id:id,target_column_id:stage};
const create={operation_id:id,process_id:id,department_id:null,team_id:null,title:"Fixture",description:""};
Deno.test("all nineteen workflow routes dispatch exactly one allowlisted RPC and preserve decimal revision",async()=>{
 const cases=[
 ["crm_request_create_field_options",{process_id:id,department_id:null,team_id:null},"local_crm_request_create_field_options",{p_process:id,p_department:null,p_team:null}],
 ["crm_request_create_configured",{...create,employee_ids:[employee],wip_reason:null,version_id:stage,initial_values:{budget:"0",reviewed:false}},"local_crm_request_create_configured",{p_operation_id:id,p_process:id,p_department:null,p_team:null,p_title:"Fixture",p_description:"",p_employees:[employee],p_wip_reason:null,p_expected_version:stage,p_initial_values:{budget:"0",reviewed:false}}],
 ["crm_request_fields",{request_id:id},"local_crm_request_fields",{p_request:id}],
 ["crm_request_fields_set",{request_id:id,revision:rev,patch:{budget:"9007199254740993.125",reviewed:false,reference:null}},"local_crm_request_fields_set",{p_request:id,p_expected_revision:rev,p_patch:{budget:"9007199254740993.125",reviewed:false,reference:null}}],
 ["crm_request_transition_approval_set",{request_id:id,revision:rev,to_stage_id:stage,approved:true},"local_crm_request_transition_approval_set",{p_request:id,p_expected_revision:rev,p_to_stage:stage,p_approved:true}],
 ["crm_request_create_responsible_options",{process_id:id,department_id:null,team_id:null,limit:50,offset:0},"local_crm_request_create_responsible_options",{p_process:id,p_department:null,p_team:null,p_limit:50,p_offset:0}],
 ["crm_request_create_with_responsibles",{...create,employee_ids:[employee,stage],wip_reason:null},"local_crm_request_create_with_responsibles",{p_operation_id:id,p_process:id,p_department:null,p_team:null,p_title:"Fixture",p_description:"",p_employees:[employee,stage],p_wip_reason:null}],
 ["crm_request_wip_audit",{request_id:id,limit:50,before:null},"local_crm_request_wip_audit",{p_request:id,p_limit:50,p_before:null}],
 ["crm_wip_rules",{process_id:null,limit:50,offset:0},"local_crm_wip_rules",{p_process:null,p_limit:50,p_offset:0}],
 ["crm_wip_rule_save",{...rule,scope:"team",department_id:null,team_id:id},"local_crm_wip_rule_save",{p_expected_revision:rev,p_rule:null,p_process:id,p_name:"Capacity",p_capacity:3,p_active:false,p_stages:[stage],p_scope:"team",p_department:null,p_team:id}],
 ["crm_wip_employee_rule_save",{...rule,employee_id:employee},"local_crm_wip_employee_rule_save",{p_expected_revision:rev,p_rule:null,p_process:id,p_name:"Capacity",p_capacity:3,p_active:false,p_stages:[stage],p_employee:employee}],
 ["crm_board_wip_warnings",{board_id:id},"local_crm_board_wip_warnings",{p_board:id}],
 ["crm_board_wip_warning_set",{board_id:id,column_id:stage,configuration_revision:rev,warning_limit:null},"local_crm_board_wip_warning_set",{p_board:id,p_expected_revision:rev,p_column:stage,p_limit:null}],
 ["crm_request_responsibles_set",{request_id:id,revision:rev,employee_ids:[employee],wip_reason:null},"local_crm_request_responsibles_set",{p_request:id,p_expected_revision:rev,p_employees:[employee],p_wip_reason:null}],
 ["crm_request_handoff_many",{...transition,next_responsible_ids:[employee],wip_reason:" Urgent "},"local_crm_request_handoff_many",{p_request:id,p_expected_revision:rev,p_to_stage:stage,p_confirmed:true,p_next_responsibles:[employee],p_wip_reason:"Urgent"}],
 ["crm_board_handoff_many",{...transition,...board,next_responsible_ids:[],wip_reason:null},"local_crm_board_handoff_many",{p_request:id,p_expected_revision:rev,p_to_stage:stage,p_confirmed:true,p_next_responsibles:[],p_wip_reason:null,p_board:id,p_source:id,p_target:stage}],
 ["crm_request_create_override",{...create,wip_reason:" Urgent "},"local_crm_request_create_once_override",{p_operation_id:id,p_process:id,p_department:null,p_team:null,p_title:"Fixture",p_description:"",p_wip_reason:"Urgent"}],
 ["crm_request_transition_override",{...transition,wip_reason:"Urgent"},"local_crm_request_transition_checked_override",{p_request:id,p_expected_revision:rev,p_to_stage:stage,p_confirmed:true,p_wip_reason:"Urgent"}],
 ["crm_board_move_override",{...transition,...board,wip_reason:"Urgent"},"local_crm_board_move_override",{p_request:id,p_expected_revision:rev,p_to_stage:stage,p_confirmed:true,p_wip_reason:"Urgent",p_board:id,p_source:id,p_target:stage}],
 ] as const;
 for(const [op,payload,name,params] of cases){
  const f=fixture();
  const response=await request(op,{...payload,p_token:"untrusted",actor_id:employee,role:"superuser"},f.rpc);
  eq(response.status,200);eq(response.body,{data:{revision:rev}});
  eq(f.calls,[{name,params:{p_token:token,...params}}]);
 }
});
Deno.test("malformed inputs and missing session fail before RPC; unrelated ops return null",async()=>{
 const f=fixture();
 const cases:[string,unknown][]=[
 ["crm_request_create_configured",{...create,employee_ids:[],wip_reason:null,version_id:stage,initial_values:{budget:0}}],
 ["crm_request_create_configured",{...create,employee_ids:[],wip_reason:null,version_id:stage,initial_values:{reviewed:null}}],
 ["crm_request_create_configured",{...create,employee_ids:[],wip_reason:null,initial_values:{}}],
 ["crm_request_fields_set",{request_id:id,revision:rev,patch:{budget:1.5}}],
 ["crm_request_fields_set",{request_id:id,revision:rev,patch:{budget:{nested:true}}}],
 ["crm_request_fields_set",{request_id:id,revision:rev,patch:{}}],
 ["crm_request_transition_approval_set",{request_id:id,revision:rev,to_stage_id:stage,approved:"true"}],
 ["crm_request_responsibles_set",{request_id:id,revision:rev,employee_ids:[employee,employee],wip_reason:null}],
 ["crm_request_create_with_responsibles",{...create,employee_ids:[employee,employee],wip_reason:null}],
 ["crm_request_handoff_many",{...transition,next_responsible_ids:[employee,null],wip_reason:null}],
 ["crm_request_wip_audit",{request_id:id,limit:50,before:"0"}],
 ["crm_request_wip_audit",{request_id:id,limit:101,before:null}],
 ["crm_wip_rules",{process_id:null,limit:50,offset:-1}],
 ["crm_wip_employee_rule_save",{...rule,employee_id:employee,stage_ids:[stage,stage.toUpperCase()]}],
 ["crm_wip_rule_save",{...rule,scope:"global",department_id:id,team_id:null}],
 ["crm_wip_employee_rule_save",{...rule,employee_id:null}],
 ["crm_board_wip_warning_set",{board_id:id,column_id:stage,configuration_revision:rev,warning_limit:0}],
 ["crm_request_responsibles_set",{request_id:id,revision:Number("9223372036854775807"),employee_ids:[employee],wip_reason:null}],
 ["crm_request_responsibles_set",{request_id:id,revision:"9223372036854775808",employee_ids:[employee],wip_reason:null}],
 ["crm_request_handoff_many",{...transition,next_responsible_ids:[employee],wip_reason:" \t\n"}],
 ["crm_board_handoff_many",{...transition,...board,next_responsible_ids:[]}],
 ["crm_request_create_override",{...create,wip_reason:""}],
 ["crm_request_transition_override",{...transition,confirmed:"true",wip_reason:"Urgent"}],
 ["crm_board_move_override",{...transition,...board,target_column_id:"bad",wip_reason:"Urgent"}],
 ["crm_request_wip_audit",[]],
 ];
 for(const [op,payload] of cases)eq((await request(op,payload,f.rpc)).status,400);
 eq((await request("crm_request_wip_audit",{request_id:id,limit:50,before:null},f.rpc,"")).status,401);
 eq(await handleWipRoute("crm_employee_create",{},token,f.rpc),null);
 eq(f.calls.length,0);
});
Deno.test("SQL errors yield stable safe HTTP contracts without leaking private diagnostics",async()=>{
 const payload={request_id:id,revision:rev,employee_ids:[employee],wip_reason:null};
 const cases=[
 [{code:"P0001",details:"CRM_REQUIRED_FIELDS",message:"private bucket capacity"},409,"CRM_REQUIRED_FIELDS"],
 [{code:"P0001",details:"CRM_COMPLETION_REQUIRED",message:"private diagnostics"},409,"CRM_COMPLETION_REQUIRED"],
 [{code:"42501",message:"private bucket capacity"},403,undefined],
 [{code:"28000",message:"private bucket capacity"},401,undefined],
 [{code:"40001",message:"private bucket capacity"} ,409,"WIP_CONFLICT"],
 [{code:"P0001",details:"CRM_WIP_LIMIT",message:"private bucket capacity"},409,"CRM_WIP_LIMIT"],
 [{code:"PGRST202",message:"private bucket capacity"},503,"WIP_NOT_AVAILABLE"],
 [{code:"42883",message:"private bucket capacity"},503,"WIP_NOT_AVAILABLE"],
 [{code:"22023",message:"private bucket capacity"},422,"WIP_INVALID"],
 [{code:"55000",message:"private bucket capacity"},422,"WIP_INVALID"],
 ] as const;
 for(const [error,status,code] of cases){
  const f=fixture(error);const response=await request("crm_request_responsibles_set",payload,f.rpc);
  eq(response.status,status);if(code)eq(response.body.code,code);
  eq(JSON.stringify(response.body).includes("private bucket capacity"),false);eq(f.calls.length,1);
 }
 const f=fixture({code:"22023",message:"Creation operation payload mismatch"});
 const response=await request("crm_request_create_override",{...create,wip_reason:"Urgent"},f.rpc);
 eq(response.status,409);eq(response.body.code,"CREATE_PAYLOAD_CONFLICT");
 const unrelated=fixture({code:"P0001",message:"Capacity limit reached"});
 const result=await request("crm_request_responsibles_set",payload,unrelated.rpc);
 eq(result.body.code==="CRM_WIP_LIMIT",false);
});

Deno.test("board configured creation validates board UUID and uses atomic RPC",async()=>{
 const id="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
 const payload={board_id:id,operation_id:id,process_id:id,department_id:null,team_id:null,title:"Title",description:"",employee_ids:[],wip_reason:null,version_id:id,initial_values:{}};
 let called=0;
 const rpc=async(name:string,params:Record<string,unknown>)=>{called++;if(name!=="local_crm_board_request_create_configured"||params.p_board!==id||params.p_expected_version!==id)throw Error("Wrong RPC");return {data:{id},error:null};};
 const invalid=await handleWipRoute("crm_board_request_create_configured",{...payload,board_id:"invalid"},"a".repeat(64),rpc);
 if(invalid?.status!==400||called!==0)throw Error("Invalid board reached RPC");
 const valid=await handleWipRoute("crm_board_request_create_configured",payload,"a".repeat(64),rpc);
 if(valid?.status!==200||Number(called)!==1)throw Error("Valid board did not reach RPC");
});
