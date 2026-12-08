#!/usr/bin/env node
// Produce a phase-specific source tree only. No credentials, install or deployment.
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFileSync,writeFileSync,mkdirSync,existsSync} from "node:fs";
import {resolve,join} from "node:path";
const root=execFileSync("git",["rev-parse","--show-toplevel"],{encoding:"utf8"}).trim();
const m=JSON.parse(readFileSync(join(root,"docs/release/PREVIEW_E3_E4_MANIFEST.json"),"utf8"));
const [phase,output]=process.argv.slice(2);
if(!["e3","e4"].includes(phase)||!output)throw Error("Usage: node scripts/prepare-preview-ui.mjs e3|e4 <new-output-dir>");
const out=resolve(output);
if(existsSync(out))throw Error("Output directory already exists");
const source=m[phase].source,guard=m.frontend;
if(!/^[a-f0-9]{40}$/.test(source)||!/^[a-f0-9]{40}$/.test(guard.guard_source)||guard.deployment_authorized!==false)throw Error("Invalid source or release boundary");
const git=(args,opts={})=>execFileSync("git",args,{cwd:root,maxBuffer:128*1024*1024,...opts});
const blob=data=>createHash("sha1").update("blob "+data.length+"\0").update(data).digest("hex");
const files=guard.guard_files.map(({path,base_blob,guard_blob})=>{
 const base=git(["show",source+":"+path]),replacement=git(["show",guard.guard_source+":"+path]);
 if(blob(base)!==base_blob||blob(replacement)!==guard_blob)throw Error("Guard source mismatch: "+path);
 return [path,replacement];
});
const archive=git(["archive","--format=tar",source,...guard.archive_paths]);
mkdirSync(out,{recursive:false});
execFileSync("tar",["-xf","-","-C",out],{input:archive,maxBuffer:128*1024*1024});
for(const [path,data] of files)writeFileSync(join(out,path),data);
// TypeScript includes regression tests that import shared Gateway helpers.
// Include precisely the selective bundle, never the unapproved full Gateway.
const gateway=m[phase].gateway;
const gatewayDir=join(out,"supabase/functions/crm-gateway");
mkdirSync(gatewayDir,{recursive:true});
for(const [name,hash] of Object.entries(gateway.source_blobs)){
 const data=git(["show",source+":supabase/functions/crm-gateway/"+name]);
 if(blob(data)!==hash)throw Error("Gateway test dependency mismatch: "+name);
 let selected=data;
 if(name==="index.ts"){
  const s=data.toString("utf8");
  const start=s.indexOf("    // Owner-bound account lifecycle.");
  const end=s.indexOf('    if (op === "crm_org_get"',start);
  if(start<0||end<=start)throw Error("Invalid onboarding exclusion");
  selected=Buffer.from(s.slice(0,start)+s.slice(end),"utf8");
  if(blob(selected)!==gateway.selected_index_blob)throw Error("Selected Gateway index mismatch");
 }
 if(/\bcrm_employee_(?:create|active_set)\b/.test(selected.toString("utf8")))throw Error("Unexpected employee lifecycle route");
 writeFileSync(join(gatewayDir,name),selected,{flag:"wx"});
}

if(!readFileSync(join(out,"src/lib/api/organization.ts"),"utf8").includes("employeeOnboardingEnabled:boolean=false"))throw Error("Guard not disabled");
writeFileSync(join(out,"RELEASE_SOURCE.json"),JSON.stringify({phase,source,guard_source:guard.guard_source,guard_files:guard.guard_files,gateway_test_dependencies:gateway.source_blobs,selected_gateway_index_blob:gateway.selected_index_blob,deployment_authorized:false},null,2)+"\n");
console.log("Prepared "+phase+" source "+source+" with pinned inactive E5 guard, not deployed.");
