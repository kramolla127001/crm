import {describe,expect,it} from "vitest";
import {isUuid} from "../../supabase/functions/crm-gateway/uuid-validation";

describe("CRM upload draft UUID validation",()=>{
 it("accepts normal five-group UUIDs used by real task drafts and files",()=>{
  expect(isUuid("d5bd1eb0-6f39-48ee-bf6a-922b84d08e29")).toBe(true);
  expect(isUuid("c87676b1-f9b4-46aa-87d3-423bae999672")).toBe(true);
  expect(isUuid("7e8780c7-bf85-4395-b346-e21b740f7dcd")).toBe(true);
  expect(isUuid("A1111111-1111-4111-8111-111111111111")).toBe(true);
 });
 it("rejects shortened IDs, absent values and malformed requests",()=>{
  expect(isUuid("d5bd1eb0-6f39-48ee-922b84d08e29")).toBe(false);
  expect(isUuid("")).toBe(false);
  expect(isUuid(null)).toBe(false);
  expect(isUuid(undefined)).toBe(false);
  expect(isUuid({draft_id:"d5bd1eb0-6f39-48ee-bf6a-922b84d08e29"})).toBe(false);
  expect(isUuid("d5bd1eb0-6f39-48ee-bf6a-922b84d08e29/../../other")).toBe(false);
 });
});
