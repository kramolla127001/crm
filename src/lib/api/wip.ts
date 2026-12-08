import { gateway } from "../local-client";
import type { BoardMoveCommand } from "./canonical-boards";
import type { HandoffResult } from "./requests";
export type WipScope="global"|"department"|"team"|"employee";
export type WipRule={id:string;process_id:string;name:string;scope:WipScope;department_id:string|null;team_id:string|null;employee_id:string|null;capacity:number;active:boolean;stage_ids:string[]};
export type WipRulePage={items:WipRule[];next_offset:number|null;configuration_revision:string};
type RuleBase={rule_id:string|null;process_id:string;name:string;capacity:number;active:boolean;stage_ids:string[];configuration_revision:string};
export type WipRuleSave=RuleBase&(
 {scope:"global";department_id:null;team_id:null}|
 {scope:"department";department_id:string;team_id:null}|
 {scope:"team";department_id:null;team_id:string}|
 {scope:"employee";employee_id:string});
export const listWipRules=(process_id:string|null=null,offset=0)=>gateway<WipRulePage>("crm_wip_rules",{process_id,limit:50,offset});
export function saveWipRule(input:WipRuleSave){
 if(input.scope==="employee"){
  const {scope: _scope,...payload}=input;
  return gateway<WipRule&{configuration_revision:string}>("crm_wip_employee_rule_save",payload);
 }
 return gateway<WipRule&{configuration_revision:string}>("crm_wip_rule_save",input);
}
export type BoardWipWarning={column_id:string;warning_limit:number|null;visible_active_count:string|null;warning:boolean};
export const getBoardWipWarnings=(board_id:string)=>gateway<{items:BoardWipWarning[];configuration_revision?:string}>("crm_board_wip_warnings",{board_id});
export const setBoardWipWarning=(board_id:string,column_id:string,configuration_revision:string,warning_limit:number|null)=>
 gateway<{column_id:string;warning_limit:number|null;configuration_revision:string}>("crm_board_wip_warning_set",{board_id,column_id,configuration_revision,warning_limit});
export const handoffBoardCard=(input:BoardMoveCommand,next_responsible_id:string|null,wip_reason:string|null=null)=>
 gateway<HandoffResult>("crm_board_handoff",{...input,next_responsible_id,wip_reason});

export type WipAuditEvent={revision:string;actor_name:string;reason:string;created_at:string;action:string};
export type WipAuditPage={items:WipAuditEvent[];next_before:string|null};
export const listRequestWipAudit=(request_id:string,before:string|null=null)=>gateway<WipAuditPage>("crm_request_wip_audit",{request_id,limit:50,before});

export const handoffBoardCardMany=(input:BoardMoveCommand,next_responsible_ids:string[],wip_reason:string|null=null)=>gateway<import("./requests").MultiHandoffResult>("crm_board_handoff_many",{...input,next_responsible_ids,wip_reason});
