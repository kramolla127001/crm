import {describe,it,expect} from "vitest";
import {settingsSections,settingsNavigationActive} from "@/lib/settings-navigation";
const actor=(role:string,permissions:string[]=[],active=true)=>({id:"synthetic",role,permissions,active});
describe("central settings navigation",()=>{
 it("shows only canonical owner configuration",()=>{
  const sections=settingsSections(actor("superuser"));
  expect(sections.filter(s=>s.group==="canonical").map(s=>s.id)).toEqual(["roles","organization","boards","audit","system"]);
  expect(sections.find(s=>s.id==="boards")?.to).toBe("/canonical-boards");
  expect(sections.every(s=>s.group==="canonical")).toBe(true);
 });
 it("does not grant configuration access through ordinary business permissions",()=>{
  expect(settingsSections(actor("operator",["tasks.create","analytics.view","categories.view"]))).toEqual([]);
  expect(settingsSections(actor("operator",["employees.manage"]))).toEqual([]);
  expect(settingsSections(actor("operator",["categories.edit_name"]))).toEqual([]);
  expect(settingsSections(actor("technical_specialist",["security.unlock_accounts"]))).toEqual([]);
 });
 it("denies inactive, pending and missing actors",()=>{
  expect(settingsSections(actor("superuser",[],false))).toEqual([]);
  expect(settingsSections(actor("pending",["employees.manage"]))).toEqual([]);
  expect(settingsSections(null)).toEqual([]);
 });
 it("highlights settings routes without misclassifying operational boards",()=>{
  for(const path of ["/settings","/system-settings","/admin-audit","/processes","/roles","/organization","/canonical-boards","/settings/"])expect(settingsNavigationActive(path)).toBe(true);
  for(const path of ["/requests","/analytics","/canonical-analytics","/boards","/employees","/categories","/roles-other","/settings-other"])expect(settingsNavigationActive(path)).toBe(false);
 });
});
