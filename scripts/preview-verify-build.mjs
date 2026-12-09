#!/usr/bin/env node
// Vercel Preview test runner. No deployment, migration, or access to live data.
import {spawnSync} from "node:child_process";
import {mkdtempSync,rmSync,readFileSync} from "node:fs";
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
const build=run("frontend-build","bun",["run","build"],{env:realEnv});
run("inventory","node",["scripts/check-test-inventory.mjs"]);
if(build)run("typescript","bun",["run","typecheck"]);
else results.push({label:"typescript",pass:false,skipped:"route generation failed"});
run("lint-quality","bun",["run","lint:quality"]);
run("vitest","bun",["run","test"]);
run("export-contract","npm",["exec","--yes","--package=node@22.16.0","--","node","--experimental-transform-types","--test","scripts/analytics-export-contract.test.mjs"]);
run("baseline-comparator","node",["--test","scripts/compare-preview-baseline.test.mjs"]);
const deno=(label,args)=>run(label,"npm",["exec","--yes","--package=deno@2.9.8","--","deno",...args]);
deno("deno-wip-check",["check","--no-config","supabase/functions/crm-gateway/wip-routes.ts","docs/e3/wip-gateway.deno.test.ts"]);
deno("deno-wip-test",["test","--no-config","docs/e3/wip-gateway.deno.test.ts"]);
deno("deno-analytics-check",["check","--no-config","supabase/functions/crm-gateway/analytics-routes.ts","docs/e6/analytics-gateway.deno.test.ts"]);
deno("deno-analytics-test",["test","--no-config","docs/e6/analytics-gateway.deno.test.ts"]);
deno("deno-full-gateway",["check","--no-config","--no-lock","supabase/functions/crm-gateway/index.ts"]);
const manifest=JSON.parse(readFileSync("docs/release/PREVIEW_E3_E6_RELEASE_CANDIDATE.json","utf8"));
const history=spawnSync("git",["cat-file","-e",manifest.source+"^{commit}"],{env:testEnv,stdio:"ignore"}).status===0;
const tmp=mkdtempSync(join(tmpdir(),"crm-preview-verify-"));
try {
 if(history){
  const out=join(tmp,"release");
  if(run("offline-release-package","node",["scripts/prepare-e3-e6-release-candidate.mjs",out])){
   run("release-checksums","sha256sum",["-c","SHA256SUMS"],{cwd:out});
   deno("deno-selected-gateway",["check","--no-config","--no-lock",resolve(out,"frontend/supabase/functions/crm-gateway/index.ts")]);
  }
 }else{
  console.log("[CRM_VERIFY] SKIP offline-release-package: Vercel shallow checkout does not contain pinned history");
  results.push({label:"offline-release-package",pass:null,skipped:"pinned history unavailable"});
 }
}finally{rmSync(tmp,{recursive:true,force:true});}
console.log("[CRM_VERIFY] SUMMARY "+JSON.stringify(results));
if(results.some(r=>r.pass===false))process.exit(1);
