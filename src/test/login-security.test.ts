import {describe,expect,it} from "vitest";
import {hmacLookup} from "../../supabase/functions/crm-gateway/login-security";

describe("Login abuse security helpers",()=>{
 it("hashes sensitive login keys with a server-only HMAC secret",async()=>{
  const first=await hmacLookup("server-key-a","target-login:employee");
  expect(first).toMatch(/^[a-f0-9]{64}$/);
  expect(first).toBe(await hmacLookup("server-key-a","target-login:employee"));
  expect(first).not.toBe(await hmacLookup("server-key-b","target-login:employee"));
  expect(first).not.toBe(await hmacLookup("server-key-a","target-login:someone-else"));
 });
 it("keeps rate-limit target identity independent of request source",async()=>{
  const name="target-login:employee";
  expect(await hmacLookup("pepper",name)).toBe(await hmacLookup("pepper",name));
  expect(await hmacLookup("pepper","agent:browser-A")).not.toBe(
   await hmacLookup("pepper","agent:browser-B"));
 });
});
