import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {compareBaseline} from "./compare-preview-baseline.mjs";
const expected=JSON.parse(readFileSync(new URL("../docs/release/PREVIEW_BASELINE_EVIDENCE.json",import.meta.url),"utf8"));
test("identical metadata passes",()=>assert.deepEqual(compareBaseline(expected,structuredClone(expected)),[]));
test("data count and schema ACL/definition changes fail closed",()=>{
 const altered=structuredClone(expected);
 altered.counts.explicit_role_grants=1;
 altered.schema_fingerprints.function.sha256="0".repeat(64);
 assert.deepEqual(compareBaseline(expected,altered),["counts.explicit_role_grants","schema_fingerprints.function.sha256"]);
});
test("migration drift and missing fingerprint fail closed",()=>{
 const altered=structuredClone(expected);
 altered.latest_migration="20261208000000";
 delete altered.schema_fingerprints.policy;
 assert.deepEqual(compareBaseline(expected,altered),["latest_migration","schema_fingerprints.policy"]);
});
test("partial report cannot pass",()=>assert.ok(compareBaseline(expected,{report_version:1}).length>0));

import {verifyVercelConfig} from "./verify-preview-vercel-config.mjs";
const vercelConfig={"$schema":"https://openapi.vercel.sh/vercel.json",framework:"tanstack-start",installCommand:"bun install --frozen-lockfile",buildCommand:"node scripts/preview-verify-build.mjs",regions:["fra1"]};
const configPin="695ba27afe8d840af6fcddf82bd53ee8e624aa4a";
const compactConfig=Buffer.from(JSON.stringify(vercelConfig)+"\n");
test("exact pinned Vercel source passes in both modes",()=>{
 const pretty=Buffer.from(JSON.stringify(vercelConfig,null,2)+"\n");
 assert.equal(verifyVercelConfig(pretty,configPin),true);
 assert.equal(verifyVercelConfig(pretty,configPin,true),true);
});
test("observed Vercel compact form passes only with explicit normalization option",()=>{
 assert.equal(verifyVercelConfig(compactConfig,configPin),false);
 assert.equal(verifyVercelConfig(compactConfig,configPin,true),true);
});
test("normalization never accepts changed config, reordered fields, or duplicate keys",()=>{
 const changed=[{...vercelConfig,buildCommand:"bun run build"},{...vercelConfig,regions:["iad1"]},{...vercelConfig,unexpected:true},{regions:vercelConfig.regions,...vercelConfig}];
 for(const value of changed)assert.equal(verifyVercelConfig(Buffer.from(JSON.stringify(value)+"\n"),configPin,true),false);
 const duplicate=compactConfig.toString("utf8").replace("{",'{"framework":"vite",');
 for(const value of [duplicate,compactConfig.toString("utf8").trim(),"not JSON",JSON.stringify(vercelConfig,null,4)+"\n"])
  assert.equal(verifyVercelConfig(Buffer.from(value),configPin,true),false);
 assert.equal(verifyVercelConfig(compactConfig,"bad-pin",true),false);
});
