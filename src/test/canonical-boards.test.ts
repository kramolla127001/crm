import {describe,it,expect,vi} from "vitest";
import {gateway} from "@/lib/local-client";
import {listBoards,getBoard,saveBoard,listBoardCards,boardProblems,isBoardConfig} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
describe("canonical boards",()=>{
 it("validates stage uniqueness within each board",()=>{
  const columns=[{id:"a",name:"New",stage_ids:["s1","s2"]},{id:"b",name:"Done",stage_ids:["s3"]}];
  expect(boardProblems(columns)).toEqual([]);
  expect(boardProblems([...columns,{id:"c",name:"Duplicate",stage_ids:["s1"]}])).not.toEqual([]);
  expect(boardProblems([])).not.toEqual([]);
 });
 it("distinguishes owner configuration from viewer projection",()=>{
  const view={id:"b",name:"Board",active:true,columns:[{id:"c",name:"New"}]};
  expect(isBoardConfig(view)).toBe(false);
  expect(isBoardConfig({...view,columns:[{id:"c",name:"New",stage_ids:[]}],allowed_roles:[],configuration_revision:"0"})).toBe(true);
 });
 it("preserves revision and cursor as decimal strings",async()=>{
  const revision="9007199254740993";
  await listBoards(50);expect(gateway).toHaveBeenLastCalledWith("crm_board_list",{limit:50,offset:50});
  await getBoard("b");expect(gateway).toHaveBeenLastCalledWith("crm_board_get",{board_id:"b"});
  const input={board_id:null,name:"Board",active:true,columns:[{id:"c",name:"New",stage_ids:["s"]}],allowed_roles:["custom"],configuration_revision:revision};
  await saveBoard(input);expect(gateway).toHaveBeenLastCalledWith("crm_board_save",input);
  await listBoardCards("b","c",revision);expect(gateway).toHaveBeenLastCalledWith("crm_board_cards",{board_id:"b",column_id:"c",limit:50,before:revision});
 });
});
