import { describe,it,expect,vi } from "vitest";
import {getOrganization,saveUnit,setMembership,assignEmployeeRole,membershipActive,employeeOnboardingEnabled,createEmployeeAccount,setEmployeeActive,type OrgSnapshot} from "@/lib/api/organization";
import {gateway} from "@/lib/local-client";
vi.mock("@/lib/local-client",()=>({gateway:vi.fn()}));
const snapshot:OrgSnapshot={configuration_revision:"0",departments:[],teams:[],employees:[],roles:[],memberships:[
 {kind:"team",unit_id:"t",user_id:"u",active:true},
 {kind:"department",unit_id:"d",user_id:"u",active:false}
]};
describe("organization administration",()=>{
 it("does not expose unapproved account lifecycle RPC calls",async()=>{
  vi.mocked(gateway).mockClear();
  expect(employeeOnboardingEnabled).toBe(false);
  await expect(createEmployeeAccount("fixture","Synthetic fixture","not-a-live-secret","0")).rejects.toThrow("не включено");
  await expect(setEmployeeActive("fixture",true,"0")).rejects.toThrow("Активация сотрудников не включена в текущий релиз.");
  expect(gateway).not.toHaveBeenCalled();
 });
 it("keeps team and department membership independent",()=>{
  expect(membershipActive(snapshot,"team","t","u")).toBe(true);
  expect(membershipActive(snapshot,"department","d","u")).toBe(false);
  expect(membershipActive(snapshot,"team","t","other")).toBe(false);
 });
 it("sends explicit operations with decimal revisions",async()=>{
  const revision="9007199254740993";
  await getOrganization();
  expect(gateway).toHaveBeenLastCalledWith("crm_org_get",{});
  const unit={configuration_revision:revision,kind:"team" as const,unit_id:null,department_id:"d",name:"Team"};
  await saveUnit(unit);
  expect(gateway).toHaveBeenLastCalledWith("crm_org_unit_save",unit);
  const member={configuration_revision:revision,kind:"team" as const,unit_id:"t",user_id:"u",active:false};
  await setMembership(member);
  expect(gateway).toHaveBeenLastCalledWith("crm_org_membership_set",member);
  await assignEmployeeRole("u",null,revision);
  expect(gateway).toHaveBeenLastCalledWith("crm_employee_role_set",{user_id:"u",role:null,configuration_revision:revision});
 });
});
