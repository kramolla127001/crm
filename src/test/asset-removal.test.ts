import { describe, expect, it } from "vitest";
import { canRemoveAsset } from "@/lib/permissions";
import type { AssetKind, Task } from "@/lib/types";

const task={
  created_by:"owner",creator_id:"creator",stylist_id:"stylist",designer_id:"designer",
  status:"completed",
} as Task;

describe("Photo removal controls",()=>{
  const cases:{kind:AssetKind;user:string;permission:string}[]=[
    {kind:"manager_reference",user:"owner",permission:"files.upload_manager"},
    {kind:"stylist_reference",user:"stylist",permission:"files.upload_stylist"},
    {kind:"ai",user:"creator",permission:"files.upload_ai"},
    {kind:"design",user:"designer",permission:"files.upload_design"},
    {kind:"test_screenshot",user:"owner",permission:"files.upload_test"},
  ];

  it("allows authorized photo producers to archive previous-stage materials",()=>{
    for(const item of cases){
      expect(canRemoveAsset(task,{id:item.user,role:"production_head",active:true,permissions:[item.permission]},item.kind)).toBe(true);
    }
  });

  it("rejects users without matching file permission or assignment",()=>{
    for(const item of cases){
      expect(canRemoveAsset(task,{id:"other",role:"sales_manager",active:true,permissions:[item.permission]},item.kind)).toBe(false);
      expect(canRemoveAsset(task,{id:item.user,role:"sales_manager",active:true,permissions:[]},item.kind)).toBe(false);
    }
  });

  it("allows only a permitted workflow admin to remove other producers' files",()=>{
    const me={id:"admin",role:"production_head" as const,active:true,permissions:["workflow.override","files.upload_ai"]};
    expect(canRemoveAsset(task,me,"ai")).toBe(true);
    expect(canRemoveAsset(task,me,"manager_reference")).toBe(false);
    expect(canRemoveAsset(task,{...me,active:false},"ai")).toBe(false);
  });
});
