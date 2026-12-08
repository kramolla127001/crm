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
