import {describe,it,expect,vi} from "vitest";
import {gateway} from "@/lib/local-client";
import {handoffRequest,setStageResponsible,eventLabel} from "@/lib/api/requests";
import {saveWipRule,getBoardWipWarnings,setBoardWipWarning,handoffBoardCard} from "@/lib/api/wip";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const rev="9007199254740993";
describe("WIP client operations",()=>{
 it("uses explicit assignment, handoff and audit reason without numerical revision conversion",async()=>{
  await setStageResponsible("q",rev,"worker");
  expect(gateway).toHaveBeenLastCalledWith("crm_request_responsible_set",{request_id:"q",revision:rev,employee_id:"worker",wip_reason:null});
  await handoffRequest("q",rev,"stage",true,"worker","Urgent work");
  expect(gateway).toHaveBeenLastCalledWith("crm_request_handoff",{request_id:"q",revision:rev,to_stage_id:"stage",confirmed:true,next_responsible_id:"worker",wip_reason:"Urgent work"});
  expect(eventLabel("request.stage_responsible.changed")).toBe("Ответственный за этап изменён");
 });
 it("keeps employee rules and nonblocking warnings separate",async()=>{
  const base={rule_id:null,process_id:"p",name:"Capacity",capacity:3,active:true,stage_ids:["s"],configuration_revision:rev};
  await saveWipRule({...base,scope:"employee",employee_id:"u"});
  expect(gateway).toHaveBeenLastCalledWith("crm_wip_employee_rule_save",{...base,employee_id:"u"});
  await getBoardWipWarnings("b");
  expect(gateway).toHaveBeenLastCalledWith("crm_board_wip_warnings",{board_id:"b"});
  await setBoardWipWarning("b","c",rev,null);
  expect(gateway).toHaveBeenLastCalledWith("crm_board_wip_warning_set",{board_id:"b",column_id:"c",configuration_revision:rev,warning_limit:null});
 });
 it("sends atomic board handoff rather than two independent writes",async()=>{
  const input={board_id:"b",request_id:"q",source_column_id:"a",target_column_id:"c",revision:rev,to_stage_id:"s",confirmed:false};
  await handoffBoardCard(input,"u");
  expect(gateway).toHaveBeenLastCalledWith("crm_board_handoff",{...input,next_responsible_id:"u",wip_reason:null});
 });
});
