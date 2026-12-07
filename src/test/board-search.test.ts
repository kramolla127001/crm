import {describe,it,expect,vi} from "vitest";
import {gateway} from "@/lib/local-client";
import {listFilteredBoardCards,getBoardDisplay,saveBoardDisplay,defaultBoardFilters} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
describe("board search and display API",()=>{
 it("passes search and status to server before pagination, preserving cursor precision",async()=>{
  await listFilteredBoardCards("b","c","9007199254740993",{search:"  Request  ",terminal:false});
  expect(gateway).toHaveBeenLastCalledWith("crm_board_cards_filtered",{board_id:"b",column_id:"c",before:"9007199254740993",limit:50,search:"Request",terminal:false});
 });
 it("clears filter and cursor explicitly",async()=>{
  await listFilteredBoardCards("b","c",null,defaultBoardFilters);
  expect(gateway).toHaveBeenLastCalledWith("crm_board_cards_filtered",{board_id:"b",column_id:"c",before:null,limit:50,search:"",terminal:null});
 });
 it("saves display using exact configuration revision, including empty optional fields",async()=>{
  await getBoardDisplay("b");expect(gateway).toHaveBeenLastCalledWith("crm_board_display",{board_id:"b"});
  await saveBoardDisplay("b","9007199254740993",[]);
  expect(gateway).toHaveBeenLastCalledWith("crm_board_display_set",{board_id:"b",configuration_revision:"9007199254740993",card_fields:[]});
 });
});
