import {describe,expect,it} from "vitest";
import {canUnlockAccounts,canManageEmployees} from "@/lib/permissions";
import type {Profile} from "@/lib/types";

const actor=(role:string,permissions:string[]):Profile=>({
 id:role,role,permissions,full_name:role,telegram:null,active:true,
});
describe("Superuser and technical support lockout permissions",()=>{
 it("does not allow ordinary employee managers to unlock accounts",()=>{
  expect(canUnlockAccounts(actor("production_head",["employees.manage"]))).toBe(false);
 });
 it("allows the superuser to restore access without a technician role",()=>{
  expect(canUnlockAccounts(actor("superuser",["*"]))).toBe(true);
 });
 it("denies legacy technician grants under owner-only recovery",()=>{
  expect(canUnlockAccounts(actor("technical_specialist",["staff.view"]))).toBe(false);
  const tech=actor("technical_specialist",["staff.view","security.unlock_accounts"]);
  expect(canUnlockAccounts(tech)).toBe(false);
  expect(canUnlockAccounts(actor("superuser",[]))).toBe(false);
  expect(canManageEmployees(tech)).toBe(false);
 });
});
