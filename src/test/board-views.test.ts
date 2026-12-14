import {describe,it,expect,vi} from "vitest";
import {gateway} from "@/lib/local-client";
import {listBoardViews,saveBoardView,archiveBoardView,saveBoardViewGrouped,normalizeBoardGrouping} from "@/lib/api/canonical-boards";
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

describe("grouped atomic saved view API",()=>{
 it("preserves layout, revision, shared scope and grouping in one operation",async()=>{
  await saveBoardViewGrouped("b",true,{view_id:"v",revision:"9007199254740993",name:" Test ",search:" text ",terminal:false,card_fields:null},{column_order:["c2","c1"],hidden_columns:["c1"]},"responsible");
  expect(gateway).toHaveBeenLastCalledWith("crm_board_view_save_grouped",{board_id:"b",shared:true,view_id:"v",revision:"9007199254740993",name:"Test",search:"text",terminal:false,card_fields:null,column_order:["c2","c1"],hidden_columns:["c1"],group_by:"responsible"});
 });
 it("normalizes legacy and unknown values without dropping supported modes",()=>{
  for(const mode of ["none","priority","responsible"])expect(normalizeBoardGrouping(mode)).toBe(mode);
  expect(normalizeBoardGrouping("process")).toBe("none");expect(normalizeBoardGrouping(undefined)).toBe("none");expect(normalizeBoardGrouping("invalid")).toBe("none");
 });
});
