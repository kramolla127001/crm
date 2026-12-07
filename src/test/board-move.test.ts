import {describe,it,expect,vi} from "vitest";
import {gateway} from "@/lib/local-client";
import {boardMoveChoices,getBoardMoveOptions,moveBoardCard,type BoardMoveOptions} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const source={board_id:"board",request_id:"request",source_column_id:"source",revision:"9007199254740993"};
const options:BoardMoveOptions={request_id:"request",source_column_id:"source",revision:source.revision,choices:[
 {to_stage_id:"a",name:"Review",column_id:"target",column_name:"Review",require_confirmation:true,blocked_reason:null},
 {to_stage_id:"b",name:"Finish",column_id:"target",column_name:"Review",require_confirmation:false,blocked_reason:"description"},
 {to_stage_id:"c",name:"Other",column_id:"other",column_name:"Other",require_confirmation:false,blocked_reason:null}
]};
describe("board move contract",()=>{
 it("keeps all permitted stage choices for an aggregated column",()=>{
  expect(boardMoveChoices(options,"target").map(c=>c.to_stage_id)).toEqual(["a","b"]);
  expect(boardMoveChoices(options,"missing")).toEqual([]);
  expect(boardMoveChoices(options,null)).toEqual(options.choices);
 });
 it("sends explicit source/target and exact request revision",async()=>{
  await getBoardMoveOptions(source);expect(gateway).toHaveBeenLastCalledWith("crm_board_move_options",source);
  const command={...source,target_column_id:"target",to_stage_id:"a",confirmed:true};
  await moveBoardCard(command);expect(gateway).toHaveBeenLastCalledWith("crm_board_move",command);
 });
});
