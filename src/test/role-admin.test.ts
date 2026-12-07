import { describe, expect, it, vi } from "vitest";
import { getRoleAdmin, renameRole, saveRoleGrant, toggleScope, grantProblem, type Grant, type AdminOperation } from "@/lib/api/role-admin";
import { gateway } from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const op:AdminOperation={key:"requests.transition",label:"Переход",group:"Заявки",scopes:["created","assigned","team","department","process","all"]};
const base:Grant={key:op.key,scopes:["created"],processes:[]};
describe("role administration",()=>{
  it("allows all six scopes independently",()=>{
    let grant=base;
    for(const scope of op.scopes)grant=toggleScope(grant,scope,true);
    expect(grant.scopes).toEqual(op.scopes);
    expect(base.scopes).toEqual(["created"]);
  });
  it("requires explicit active process selection",()=>{
    const grant=toggleScope(base,"process",true);
    expect(grantProblem(grant,op,[])).not.toBeNull();
    expect(grantProblem({...grant,processes:["p"]},op,[{id:"p",name:"P",active:false}])).not.toBeNull();
    expect(grantProblem({...grant,processes:["p"]},op,[{id:"p",name:"P",active:true}])).toBeNull();
  });
  it("clears process IDs when the corresponding scope is removed",()=>{
    const grant:Grant={...base,scopes:["created","process"],processes:["p"]};
    expect(toggleScope(grant,"process",false)).toEqual(base);
  });
  it("rejects inapplicable scope on creation but permits empty revocation",()=>{
    const create={...op,key:"tasks.create",scopes:op.scopes.filter(s=>s!=="assigned")};
    expect(grantProblem({key:create.key,scopes:["assigned"],processes:[]},create,[])).not.toBeNull();
    expect(grantProblem({key:create.key,scopes:[],processes:[]},create,[])).toBeNull();
  });
  it("uses explicit admin operations and string revisions",async()=>{
    const revision="9007199254740993";
    await getRoleAdmin();
    expect(gateway).toHaveBeenLastCalledWith("crm_role_admin_get",{});
    await renameRole("custom_test","Роль",revision);
    expect(gateway).toHaveBeenLastCalledWith("crm_role_rename",{role:"custom_test",name:"Роль",configuration_revision:revision});
    await saveRoleGrant("custom_test",base,revision);
    expect(gateway).toHaveBeenLastCalledWith("crm_role_grant_set",{role:"custom_test",...base,configuration_revision:revision});
  });
});
