import { describe, expect, it, vi } from "vitest";
import { getRoleAdmin, renameRole, saveRoleGrant, toggleScope, grantProblem, configuredGrant,configuredGrantSummary,roleOperationGroups,roleConfigurationWarnings,type RoleAdminSnapshot, type Grant, type AdminOperation } from "@/lib/api/role-admin";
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

describe("role configuration diagnostics",()=>{
 const role={slug:"custom_test",name:"Operator",active:true,grants:[{...base,scopes:["created","all"] as Grant["scopes"]}]};
 const snapshot:RoleAdminSnapshot={configuration_revision:"1",roles:[role],processes:[],operations:[op,{key:"tasks.view_details",label:"Просмотр",group:"Заявки",scopes:op.scopes}]};
 it("filters server supported operations without introducing grants",()=>{
  expect(roleOperationGroups(snapshot,role,"переход","granted")[0]?.operations).toEqual([op]);
  expect(roleOperationGroups(snapshot,role,"","denied")[0]?.operations.map(o=>o.key)).toEqual(["tasks.view_details"]);
  expect(configuredGrant(role,"tasks.view_details").scopes).toEqual([]);
  expect(configuredGrantSummary(role.grants[0]!,[])).toContain("Все заявки");
 });
 it("warns about redundant all scope, missing view grant and inactive role",()=>{
  const warnings=roleConfigurationWarnings({...role,active:false},snapshot);
  expect(warnings).toHaveLength(3);
  expect(warnings.some(w=>w.includes("Все заявки"))).toBe(true);
  expect(warnings.some(w=>w.includes("просмотра карточки"))).toBe(true);
 });
});
