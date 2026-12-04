import {describe,expect,it} from "vitest";
import {isValidTelegramId} from "@/lib/staff-account";
describe("Staff account field rules",()=>{
 it("allows omitted Telegram IDs and stores IDs as digit strings",()=>{
  for(const id of [""," ","123456789","99999999999999999999"]){
   expect(isValidTelegramId(id)).toBe(true);
  }
  for(const bad of ["@username","123 456","0","-10012345","abc","123.45","999999999999999999999"]){
   expect(isValidTelegramId(bad)).toBe(false);
  }
 });
});
