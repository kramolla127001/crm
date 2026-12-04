import {describe,expect,it} from "vitest";
import {effectiveAccountActive} from "@/lib/account-access";

describe("Effective employee activation checkbox",()=>{
 it("is checked only when the profile is active and no security ban is in force",()=>{
  expect(effectiveAccountActive(true,{is_locked:false})).toBe(true);
  expect(effectiveAccountActive(true,{is_locked:true})).toBe(false);
  expect(effectiveAccountActive(false,{is_locked:false})).toBe(false);
  expect(effectiveAccountActive(false,{is_locked:true})).toBe(false);
 });
 it("does not briefly show checked while security state is still loading",()=>{
  expect(effectiveAccountActive(true,undefined)).toBe(false);
 });
 it("returns checked after a temporary ban has expired and the server marks it unlocked",()=>{
  expect(effectiveAccountActive(true,{is_locked:false})).toBe(true);
 });
});
