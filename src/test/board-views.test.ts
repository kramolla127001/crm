import {describe,it,expect,vi} from "vitest";
import {gateway} from "@/lib/local-client";
import {listBoardViews,saveBoardView,archiveBoardView} from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
describe("personal saved views API",()=>{
 it("lists only the requested board without passing an actor",async()=>{
  await listBoardViews("b");expect(gateway).toHaveBeenLastCalledWith("crm_board_views",{board_id:"b"});
 });
 it("preserves null inheritance and exact decimal revision",async()=>{
  await saveBoardView("b",{view_id:"v",revision:"9007199254740993",name:" Test ",search:" text ",terminal:false,card_fields:null});
  expect(gateway).toHaveBeenLastCalledWith("crm_board_view_save",{board_id:"b",view_id:"v",revision:"9007199254740993",name:"Test",search:"text",terminal:false,card_fields:null});
 });
 it("distinguishes new view, empty override and archive",async()=>{
  await saveBoardView("b",{view_id:null,revision:null,name:"New",search:"",terminal:null,card_fields:[]});
  expect(gateway).toHaveBeenLastCalledWith("crm_board_view_save",{board_id:"b",view_id:null,revision:null,name:"New",search:"",terminal:null,card_fields:[]});
  await archiveBoardView("b","v","9007199254740993");
  expect(gateway).toHaveBeenLastCalledWith("crm_board_view_archive",{board_id:"b",view_id:"v",revision:"9007199254740993"});
 });
});
