import { respond } from "./http.ts";
import { isUuid } from "./uuid-validation.ts";
import { safeRpcResponse } from "./rpc-errors.ts";

const operations=new Set([
 "crm_request_create_configured","crm_board_request_create_configured","crm_request_create_field_options","crm_request_fields","crm_request_fields_set","crm_request_transition_approval_set","crm_request_wip_audit","crm_wip_rules","crm_wip_rule_save","crm_wip_employee_rule_save",
 "crm_board_wip_warnings","crm_board_wip_warning_set","crm_request_create_override",
 "crm_request_transition_override","crm_board_move_override",
 "crm_request_responsibles_set","crm_request_handoff_many","crm_board_handoff_many","crm_request_create_with_responsibles","crm_request_create_responsible_options",
]);
type RpcError={code?:string;message?:string;details?:string};
export type WipRpc=(name:string,params:Record<string,unknown>)=>PromiseLike<{data:unknown;error:RpcError|null}>;
const decimal=(v:unknown):v is string=>typeof v==="string"&&/^(0|[1-9][0-9]{0,18})$/.test(v)&&BigInt(v)<=9223372036854775807n;
const nullableUuid=(v:unknown):v is string|null=>v===null||isUuid(v);
const boundedInt=(v:unknown,min:number,max:number):v is number=>typeof v==="number"&&Number.isInteger(v)&&v>=min&&v<=max;
const capacity=(v:unknown):v is number=>boundedInt(v,1,1000000);
const employeeList=(v:unknown):v is string[]=>Array.isArray(v)&&v.length<=100&&v.every(isUuid)&&new Set(v.map(x=>x.toLowerCase())).size===v.length;
const reason=(v:unknown):v is string=>typeof v==="string"&&v.trim().length>=1&&v.trim().length<=1000&&v.length<=4000;
const invalid=()=>respond({error:"Проверьте параметры WIP и назначения."},400);

/** Returns null only for an unrelated operation. Recognized WIP operations
 * never fall back to the legacy router. Authorization remains in SQL.
 * No external dependencies or credentials in this request/response adapter. */
export async function handleWipRoute(op:unknown,payload:unknown,token:string,rpc:WipRpc):Promise<Response|null>{
 if(typeof op!=="string"||!operations.has(op))return null;
 if(!/^[0-9a-f]{64}$/i.test(token))return respond({error:"Необходим вход"},401);
 if(payload===null||typeof payload!=="object"||Array.isArray(payload))return invalid();
 const {
  request_id,limit,offset,before,process_id,configuration_revision,rule_id,
  name,active,stage_ids,employee_id,scope,department_id,team_id,board_id,
  column_id,warning_limit,operation_id,title,description,wip_reason,
  revision,to_stage_id,confirmed,source_column_id,target_column_id,employee_ids,next_responsible_ids,
 }=payload as Record<string,unknown>;
 const {capacity:cap,approved}=payload as Record<string,unknown>;
 let rpcName="local_"+op;
 let params:Record<string,unknown>={p_token:token};
 if(op==="crm_request_create_field_options"){
  if(!isUuid(process_id)||!nullableUuid(department_id)||!nullableUuid(team_id))return invalid();
  params={...params,p_process:process_id,p_department:department_id,p_team:team_id};
 }else if(op==="crm_request_create_configured"||op==="crm_board_request_create_configured"){
  if(op==="crm_board_request_create_configured"&&!isUuid(board_id))return invalid();
  const {version_id,initial_values}=payload as Record<string,unknown>;
  if(!isUuid(operation_id)||!isUuid(process_id)||!isUuid(version_id)||!nullableUuid(department_id)||!nullableUuid(team_id)||typeof title!=="string"||!title.trim()||title.trim().length>200||typeof description!=="string"||description.length>20000||!employeeList(employee_ids)||(wip_reason!==null&&!reason(wip_reason)))return invalid();
  if(initial_values===null||typeof initial_values!=="object"||Array.isArray(initial_values)||JSON.stringify(initial_values).length>524288)return invalid();
  const entries=Object.entries(initial_values);
  if(entries.length>100||entries.some(([k,v])=>!(/^[a-z][a-z0-9_]{0,62}$/).test(k)||(typeof v!=="string"&&typeof v!=="boolean")||(typeof v==="string"&&v.length>10000)))return invalid();
  params={...params,p_operation_id:operation_id,p_process:process_id,p_department:department_id,p_team:team_id,p_title:title,p_description:description,p_employees:employee_ids,p_wip_reason:wip_reason===null?null:wip_reason.trim(),p_expected_version:version_id,p_initial_values:initial_values};
  if(op==="crm_board_request_create_configured")params.p_board=board_id;
 }else if(op==="crm_request_fields"||op==="crm_request_fields_set"){
  if(!isUuid(request_id))return invalid();
  params={...params,p_request:request_id};
  if(op==="crm_request_fields_set"){
   const {patch}=payload as Record<string,unknown>;
   if(!decimal(revision)||patch===null||typeof patch!=="object"||Array.isArray(patch)||JSON.stringify(patch).length>524288)return invalid();
   const entries=Object.entries(patch);
   if(entries.length<1||entries.length>100||entries.some(([k,v])=>!(/^[a-z][a-z0-9_]{0,62}$/).test(k)||(v!==null&&typeof v!=="string"&&typeof v!=="boolean")||(typeof v==="string"&&v.length>10000)))return invalid();
   params={...params,p_expected_revision:revision,p_patch:patch};
  }
 }else if(op==="crm_request_transition_approval_set"){
  if(!isUuid(request_id)||!decimal(revision)||!isUuid(to_stage_id)||typeof approved!=="boolean")return invalid();
  params={...params,p_request:request_id,p_expected_revision:revision,p_to_stage:to_stage_id,p_approved:approved};
 }else if(op==="crm_request_wip_audit"){
  if(!isUuid(request_id)||!boundedInt(limit,1,100)||(before!==null&&(!decimal(before)||before==="0")))return invalid();
  params={...params,p_request:request_id,p_limit:limit,p_before:before};
 }else if(op==="crm_request_create_responsible_options"){
  if(!isUuid(process_id)||!nullableUuid(department_id)||!nullableUuid(team_id)||!boundedInt(limit,1,100)||!boundedInt(offset,0,1000000))return invalid();
  params={...params,p_process:process_id,p_department:department_id,p_team:team_id,p_limit:limit,p_offset:offset};
 }else if(op==="crm_request_create_with_responsibles"){
  if(!isUuid(operation_id)||!isUuid(process_id)||!nullableUuid(department_id)||!nullableUuid(team_id)||typeof title!=="string"||!title.trim()||title.trim().length>200||typeof description!=="string"||description.length>20000||!employeeList(employee_ids)||(wip_reason!==null&&!reason(wip_reason)))return invalid();
  params={...params,p_operation_id:operation_id,p_process:process_id,p_department:department_id,p_team:team_id,p_title:title,p_description:description,p_employees:employee_ids,p_wip_reason:wip_reason===null?null:wip_reason.trim()};
 }else if(op==="crm_request_responsibles_set"||op==="crm_request_handoff_many"||op==="crm_board_handoff_many"){
  if(!isUuid(request_id)||!decimal(revision)||(wip_reason!==null&&!reason(wip_reason)))return invalid();
  params={...params,p_request:request_id,p_expected_revision:revision,p_wip_reason:wip_reason===null?null:wip_reason.trim()};
  if(op==="crm_request_responsibles_set"){
   if(!employeeList(employee_ids))return invalid();params={...params,p_employees:employee_ids};
  }else{
   if(!isUuid(to_stage_id)||typeof confirmed!=="boolean"||!employeeList(next_responsible_ids))return invalid();
   params={...params,p_to_stage:to_stage_id,p_confirmed:confirmed,p_next_responsibles:next_responsible_ids};
   if(op==="crm_board_handoff_many"){
    if(!isUuid(board_id)||!isUuid(source_column_id)||!isUuid(target_column_id))return invalid();
    params={...params,p_board:board_id,p_source:source_column_id,p_target:target_column_id};
   }
  }
 }else if(op==="crm_wip_rules"){
  if(!nullableUuid(process_id)||!boundedInt(limit,1,100)||!boundedInt(offset,0,1000000))return invalid();
  params={...params,p_process:process_id,p_limit:limit,p_offset:offset};
 }else if(op==="crm_wip_rule_save"||op==="crm_wip_employee_rule_save"){
  if(!decimal(configuration_revision)||!nullableUuid(rule_id)||!isUuid(process_id)||
   typeof name!=="string"||!name.trim()||name.length>120||!capacity(cap)||typeof active!=="boolean"||
   !Array.isArray(stage_ids)||stage_ids.length<1||stage_ids.length>512||!stage_ids.every(isUuid)||
   new Set(stage_ids.map(s=>s.toLowerCase())).size!==stage_ids.length)return invalid();
  params={...params,p_expected_revision:configuration_revision,p_rule:rule_id,p_process:process_id,p_name:name,p_capacity:cap,p_active:active,p_stages:stage_ids};
  if(op==="crm_wip_employee_rule_save"){
   if(!isUuid(employee_id))return invalid();
   params={...params,p_employee:employee_id};
  }else{
   if((scope!=="global"&&scope!=="department"&&scope!=="team")||!nullableUuid(department_id)||!nullableUuid(team_id)||
    (scope==="global"&&(department_id!==null||team_id!==null))||
    (scope==="department"&&(!isUuid(department_id)||team_id!==null))||
    (scope==="team"&&(!isUuid(team_id)||department_id!==null)))return invalid();
   params={...params,p_scope:scope,p_department:department_id,p_team:team_id};
  }
 }else if(op==="crm_board_wip_warnings"||op==="crm_board_wip_warning_set"){
  if(!isUuid(board_id))return invalid();
  params={...params,p_board:board_id};
  if(op==="crm_board_wip_warning_set"){
   if(!decimal(configuration_revision)||!isUuid(column_id)||(warning_limit!==null&&!capacity(warning_limit)))return invalid();
   params={...params,p_expected_revision:configuration_revision,p_column:column_id,p_limit:warning_limit};
  }
 }else if(op==="crm_request_create_override"){
  if(!isUuid(operation_id)||!isUuid(process_id)||!nullableUuid(department_id)||!nullableUuid(team_id)||
   typeof title!=="string"||!title.trim()||title.trim().length>200||
   typeof description!=="string"||description.length>20000||!reason(wip_reason))return invalid();
  rpcName="local_crm_request_create_once_override";
  params={...params,p_operation_id:operation_id,p_process:process_id,p_department:department_id,p_team:team_id,p_title:title,p_description:description,p_wip_reason:wip_reason.trim()};
 }else{
  if(!isUuid(request_id)||!decimal(revision))return invalid();
  params={...params,p_request:request_id,p_expected_revision:revision};
  if(!isUuid(to_stage_id)||typeof confirmed!=="boolean"||!reason(wip_reason))return invalid();
  params={...params,p_to_stage:to_stage_id,p_confirmed:confirmed,p_wip_reason:wip_reason.trim()};
  if(op==="crm_request_transition_override")rpcName="local_crm_request_transition_checked_override";
  if(op==="crm_board_move_override"){
   if(!isUuid(board_id)||!isUuid(source_column_id)||!isUuid(target_column_id))return invalid();
   params={...params,p_board:board_id,p_source:source_column_id,p_target:target_column_id};
  }
 }
 const {data:result,error}=await rpc(rpcName,params);
 if(error?.code==="55000"&&error.message==="Board creation context changed")return respond({error:"Доска или начальный этап изменились. Откройте форму заново.",code:"BOARD_CREATE_CONTEXT_CONFLICT"},409);
 if(error?.code==="40001")return respond({error:"Данные изменились. Обновите карточку или настройки.",code:"WIP_CONFLICT"},409);
 if(error?.code==="22023"&&error.message==="Creation operation payload mismatch")return respond({error:"Ключ отправки уже связан с другими данными. Проверьте предыдущую заявку.",code:"CREATE_PAYLOAD_CONFLICT"},409);
 if(error?.code==="22023"||error?.code==="55000")return respond({error:"Операция недоступна или параметры не соответствуют правилам.",code:"WIP_INVALID"},422);
 if(error?.code==="PGRST202"||error?.code==="42883")return respond({error:"Функциональность WIP ещё не подключена.",code:"WIP_NOT_AVAILABLE"},503);
 return error?safeRpcResponse(error):respond({data:result});
}
