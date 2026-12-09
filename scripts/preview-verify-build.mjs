#!/usr/bin/env node
// Vercel Preview test runner. No deployment, migration, or access to live data.
import {spawnSync} from "node:child_process";
import {mkdtempSync,rmSync,readFileSync,mkdirSync,writeFileSync} from "node:fs";
import {createHash} from "node:crypto";
import {tmpdir} from "node:os";
import {join,resolve} from "node:path";
const realEnv=process.env;
const branch=realEnv.VERCEL_GIT_COMMIT_REF;
const target=realEnv.VERCEL_ENV;
const results=[];
const testEnv=Object.fromEntries(["PATH","HOME","TMPDIR","LANG","LC_ALL","USER","SHELL","XDG_CACHE_HOME"].filter(k=>realEnv[k]!==undefined).map(k=>[k,realEnv[k]]));
Object.assign(testEnv,{CI:"true",VITE_SUPABASE_URL:"https://crm-test.invalid",VITE_SUPABASE_PUBLISHABLE_KEY:"test-publishable-key"});
function run(label,cmd,args,options={}){
 console.log("[CRM_VERIFY] START "+label);
 const r=spawnSync(cmd,args,{stdio:"inherit",env:options.env??testEnv,cwd:options.cwd??process.cwd(),timeout:options.timeout??240000});
 const pass=r.status===0&&!r.error;
 results.push({label,pass,exit:r.status,signal:r.signal??null,spawnError:r.error?.code??null});
 console.log("[CRM_VERIFY] "+(pass?"PASS ":"FAIL ")+label+" exit="+String(r.status));
 return pass;
}
if(branch!=="preview"){
 // Preserve the usual application build on all other branches.
 const r=spawnSync("bun",["run","build"],{stdio:"inherit",env:realEnv});
 process.exit(r.status===0?0:1);
}
if(target!=="preview"||realEnv.VITE_SUPABASE_URL?.replace(/\/$/,"")!=="https://viyntuqohngjqdtdlnhg.supabase.co"||!realEnv.VITE_SUPABASE_PUBLISHABLE_KEY){
 console.error("[CRM_VERIFY] REFUSED: Preview environment or database binding mismatch");
 process.exit(1);
}
console.log("[CRM_VERIFY] PREVIEW_ONLY "+(realEnv.VERCEL_GIT_COMMIT_SHA??"unknown")+" / Node "+process.version);
// Check source pins before the framework/build tools can rewrite config files.
const configBlob=()=>{const bytes=readFileSync("vercel.json");return createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");};
console.log("[CRM_VERIFY] VERCEL_CONFIG_BEFORE "+configBlob());
// Current verified backend bytes are independently packageable without history.
const backendTemp=mkdtempSync(join(tmpdir(),"crm-backend-candidate-"));
try{
 const out=join(backendTemp,"backend");
 if(run("current-backend-package","node",["scripts/prepare-preview-backend-candidate.mjs",out,"--vercel-normalized-config"])){
  run("backend-checksums","sha256sum",["-c","SHA256SUMS"],{cwd:out});
 }
}finally{rmSync(backendTemp,{recursive:true,force:true});}
const build=run("frontend-build","bun",["run","build"],{env:realEnv});
console.log("[CRM_VERIFY] VERCEL_CONFIG_AFTER "+configBlob());
run("inventory","node",["scripts/check-test-inventory.mjs"]);
if(build)run("typescript","bun",["run","typecheck"]);
else results.push({label:"typescript",pass:false,skipped:"route generation failed"});
run("lint-quality","bun",["run","lint:quality"]);
// Node 26 exposes a different Web Storage environment to jsdom 20.
 // Use the same exact, independently verified Node runtime as the contracts.
 run("vitest","npm",["exec","--yes","--package=node@22.16.0","--","node","node_modules/vitest/vitest.mjs","run"],{timeout:600000});
run("export-contract","npm",["exec","--yes","--package=node@22.16.0","--","node","--experimental-transform-types","--test","scripts/analytics-export-contract.test.mjs"]);
run("baseline-comparator","node",["--test","scripts/compare-preview-baseline.test.mjs"]);
const deno=(label,args)=>run(label,"npm",["exec","--yes","--package=deno@2.9.9","--","deno",...args]);
deno("deno-wip-check",["check","--no-config","supabase/functions/crm-gateway/wip-routes.ts","docs/e3/wip-gateway.deno.test.ts"]);
deno("deno-wip-test",["test","--no-config","docs/e3/wip-gateway.deno.test.ts"]);
deno("deno-analytics-check",["check","--no-config","supabase/functions/crm-gateway/analytics-routes.ts","docs/e6/analytics-gateway.deno.test.ts"]);
deno("deno-analytics-test",["test","--no-config","docs/e6/analytics-gateway.deno.test.ts"]);
deno("deno-full-gateway",["check","--no-config","--no-lock","supabase/functions/crm-gateway/index.ts"]);
const manifest=JSON.parse(readFileSync("docs/release/PREVIEW_E3_E6_RELEASE_CANDIDATE.json","utf8"));
const rehearsal=JSON.parse(readFileSync("docs/release/PREVIEW_E3_E6_REHEARSAL.json","utf8"));
const earlier=JSON.parse(readFileSync("docs/release/PREVIEW_E3_E4_MANIFEST.json","utf8"));
const gatewayRoot="supabase/functions/crm-gateway/";
const historyPins=[
 ...manifest.source_pins.map(p=>[manifest.source,p.path]),
 ...Object.keys(manifest.gateway.source_blobs).map(p=>[manifest.source,gatewayRoot+p]),
 [manifest.source,"supabase/config.toml"],
 ...manifest.frontend.guard_files.map(p=>[manifest.source,p.path]),
 ...rehearsal.phases.flatMap(p=>p.sql.map(s=>[p.source,s.path])),
 [rehearsal.functional_fixture.source,rehearsal.functional_fixture.path],
 ...["e3","e4"].flatMap(k=>[...earlier[k].sql.map(p=>[earlier[k].source,p.path]),...Object.keys(earlier[k].gateway.source_blobs).map(p=>[earlier[k].source,gatewayRoot+p])]),
];
const missing=historyPins.filter(([ref,path])=>spawnSync("git",["cat-file","-e",ref+":"+path],{env:testEnv,stdio:"ignore"}).status!==0);
const blob=bytes=>createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");
function verifyCurrent(path,expected){
 const bytes=readFileSync(path);
 if(blob(bytes)!==expected)throw Error("Current source differs from pin: "+path);
 return bytes;
}
function selectedGateway(out){
 mkdirSync(out);
 const files=Object.fromEntries(Object.entries(manifest.gateway.source_blobs).map(([name,h])=>[name,verifyCurrent(gatewayRoot+name,h)]));
 const original=files["index.ts"].toString("utf8");
 function cut(s,a,b){const start=s.indexOf(a),end=s.indexOf(b,start);if(start<0||end<=start||s.indexOf(a,start+1)>=0||s.indexOf(b,end+1)>=0)throw Error("Route boundary drift");return s.slice(0,start)+s.slice(end);}
 const selected=cut(original,"    // Owner-bound account lifecycle.",'    if (op === "crm_org_get"');
 const imp='import { handleAnalyticsRoute } from "./analytics-routes.ts";\n';
 const reduced=cut(selected,"    // E5 module availability and E6 bounded read-only analytics.",'    if (op === "crm_role_admin_get"');
 if(reduced.split(imp).length!==2||blob(Buffer.from(reduced.replace(imp,"")))!==manifest.gateway.e4_selected_index_blob)throw Error("E4 reduction mismatch");
 files["index.ts"]=Buffer.from(selected);
 if(Object.values(files).some(s=>/\bcrm_employee_(?:create|active_set)\b/.test(s.toString("utf8"))))throw Error("Unapproved route");
 for(const [name,data] of Object.entries(files))writeFileSync(join(out,name),data,{flag:"wx"});
 console.log("[CRM_VERIFY] SELECTED_INDEX "+blob(files["index.ts"]));
}
const tmp=mkdtempSync(join(tmpdir(),"crm-preview-verify-"));
try {
 if(missing.length===0){
  const out=join(tmp,"release");
  if(run("offline-release-package","node",["scripts/prepare-e3-e6-release-candidate.mjs",out])){
   run("release-checksums","sha256sum",["-c","SHA256SUMS"],{cwd:out});
   deno("deno-selected-gateway",["check","--no-config","--no-lock",resolve(out,"frontend/supabase/functions/crm-gateway/index.ts")]);
  }
 }else{
  console.log("[CRM_VERIFY] SKIP offline-release-package: "+missing.length+" pinned historical paths unavailable; full release still unverified");
  results.push({label:"offline-release-package",pass:null,skipped:"pinned history unavailable",missing:missing.length});
  // Independent current-source proof, not a reconstruction of historical Git.
  // Do not skip actual Deno checking of the exact selected Gateway.
  try{
   for(const p of rehearsal.phases)for(const row of p.sql)verifyCurrent(row.path,row.blob);
   verifyCurrent(rehearsal.functional_fixture.path,rehearsal.functional_fixture.blob);
   for(const p of manifest.frontend.guard_files)verifyCurrent(p.path,p.blob);
   const out=join(tmp,"selected-gateway");
   selectedGateway(out);
   results.push({label:"current-release-pins",pass:true});
   console.log("[CRM_VERIFY] PASS current-release-pins");
   deno("deno-selected-gateway",["check","--no-config","--no-lock",resolve(out,"index.ts")]);
  }catch(e){results.push({label:"current-release-pins",pass:false});console.error("[CRM_VERIFY] FAIL current-release-pins "+String(e.message));}
 }
}finally{rmSync(tmp,{recursive:true,force:true});}
console.log("[CRM_VERIFY] SUMMARY "+JSON.stringify(results));
if(results.some(r=>r.pass===false))process.exit(1);
