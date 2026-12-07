import { describe, expect, it, vi } from "vitest";
import { boardSaveProblems, moveBoardColumn, setBoardStage, type BoardSave } from "@/lib/api/canonical-boards";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const columns = [{id:"a", name:"New", stage_ids:["s1","s2"]}, {id:"b", name:"Done", stage_ids:["s3"]}];
const draft: BoardSave = {board_id:null,name:"Example",active:true,columns,allowed_roles:["custom"],configuration_revision:"9007199254740993"};
describe("canonical board editor",()=>{
  it("reorders presentation only, retaining IDs and memberships",()=>{
    expect(moveBoardColumn(columns,"b",-1)).toEqual([columns[1],columns[0]]);
    expect(moveBoardColumn(columns,"a",-1)).toBe(columns);
    expect(moveBoardColumn(columns,"missing",1)).toBe(columns);
    expect(columns[0]?.stage_ids).toEqual(["s1","s2"]);
  });
  it("moves stage membership between columns without duplicate mappings",()=>{
    const result=setBoardStage(columns,"b","s1",true);
    expect(result.map(c=>c.stage_ids)).toEqual([["s2"],["s3","s1"]]);
    expect(setBoardStage(result,"b","s1",true)).toEqual(result);
    expect(columns[0]?.stage_ids).toEqual(["s1","s2"]);
  });
  it("removes stage only from selected column and ignores missing target",()=>{
    expect(setBoardStage(columns,"b","s1",false)).toEqual(columns);
    expect(setBoardStage(columns,"a","s1",false)[0]?.stage_ids).toEqual(["s2"]);
    expect(setBoardStage(columns,"missing","s1",true)).toBe(columns);
  });
  it("validates exact revision, invalid roles and empty titles",()=>{
    expect(boardSaveProblems(draft,["custom"],draft.configuration_revision)).toEqual([]);
    expect(boardSaveProblems(draft,["custom"],"9007199254740992")).not.toEqual([]);
    expect(boardSaveProblems(draft,[],draft.configuration_revision)).not.toEqual([]);
    expect(boardSaveProblems({...draft,name:"  "},["custom"],draft.configuration_revision)).not.toEqual([]);
    expect(boardSaveProblems({...draft,allowed_roles:[]},[],draft.configuration_revision)).toEqual([]);
  });
});
