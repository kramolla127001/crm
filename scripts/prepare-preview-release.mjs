#!/usr/bin/env node
// Offline, fail-closed release assembly. Never calls Supabase, Vercel or deploys.
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFileSync,writeFileSync,mkdirSync,existsSync} from "node:fs";
import {resolve,join} from "node:path";
const root=execFileSync("git",["rev-parse","--show-toplevel"],{encoding:"utf8"}).trim();
const manifest=JSON.parse(readFileSync(join(root,"docs/release/PREVIEW_E3_E4_MANIFEST.json"),"utf8"));
const out=resolve(process.argv[2]??join(root,".release-preview"));
if(existsSync(out))throw Error("Output directory already exists; choose a fresh directory.");
const sha=s=>createHash("sha256").update(s).digest("hex");
const blob=s=>createHash("sha1").update("blob "+Buffer.byteLength(s)+"\0").update(s).digest("hex");
function readAt(ref,path,expected){
 if(!/^[a-f0-9]{40}$/.test(ref)||!/^[a-f0-9]{40}$/.test(expected))throw Error("Invalid source pin");
 const text=execFileSync("git",["show",ref+":"+path],{cwd:root,encoding:"utf8",maxBuffer:16*1024*1024});
 if(blob(text)!==expected)throw Error("Pinned blob mismatch: "+path);
 return text;
}
function replaceOnce(s,a,b){
 if(s.indexOf(a)<0||s.indexOf(a)!==s.lastIndexOf(a))throw Error("Missing/ambiguous selective gateway anchor: "+a.slice(0,60));
 return s.replace(a,()=>b);
}
const paths=new Map();
function add(path,content){if(paths.has(path))throw Error("Duplicate output "+path);paths.set(path,content);}
function assembleSql(phase){
 const p=manifest[phase];
 const chunks=p.sql.map(({path,blob})=>{
  const sql=readAt(p.source,path,blob);
  if(/^\s*(BEGIN|COMMIT|ROLLBACK);\s*$/m.test(sql)||/^\\/m.test(sql))throw Error("Unexpected transaction control or psql directive: "+path);
  return "-- "+path+" @ "+p.source+"\n"+sql.trimEnd()+"\n";
 });
 return chunks.join("\n");
}
function selectGateway(phase){
 const p=manifest[phase],g=p.gateway;
 const files=Object.fromEntries(Object.entries(g.source_blobs).map(([name,hash])=>[name,readAt(p.source,"supabase/functions/crm-gateway/"+name,hash)]));
 const original=files["index.ts"];
 const start=original.indexOf("    // Owner-bound account lifecycle.");
 const end=original.indexOf('    if (op === "crm_org_get"',start);
 if(start<0||end<=start||original.indexOf("    // Owner-bound account lifecycle.",start+1)>=0)throw Error("Onboarding exclusion anchor changed");
 files["index.ts"]=original.slice(0,start)+original.slice(end);
 if(blob(files["index.ts"])!==g.selected_index_blob)throw Error("Unexpected selected index delta");
 if(Object.values(files).some(s=>/\bcrm_employee_(?:create|active_set)\b/.test(s)))throw Error("Onboarding route leaked into release");
 const ops=files["wip-routes.ts"].match(/const operations=new Set\(\[([\s\S]*?)\]\)/)?.[1];
 if(!ops)throw Error("Cannot verify route allowlist");
 const names=[...ops.matchAll(/"([^"]+)"/g)].map(m=>m[1]);
 if(names.length!==g.route_count||new Set(names).size!==names.length)throw Error("Route allowlist mismatch");
 for(const [name,hash] of Object.entries(manifest.gateway_baseline.files)){
  if(!["index.ts","rpc-errors.ts"].includes(name)&&blob(files[name])!==hash)throw Error("Unexpected dependency change "+name);
 }
 if(Object.keys(files).length!==12)throw Error("Unexpected bundle size");
 return files;
}
function recoverBaseline(selected){
 const files={...selected};delete files["wip-routes.ts"];
 let s=files["index.ts"];
 s=replaceOnce(s,'import { handleWipRoute } from "./wip-routes.ts";\n',"");
 s=replaceOnce(s,"    // E3.6 explicit WIP routes, with SQL as the authorization authority.\n    const wipResponse=await handleWipRoute(op,data,token,(name,params)=>admin.rpc(name,params));\n    if(wipResponse)return wipResponse;\n","");
 s=replaceOnce(s,'      const query:unknown=data.query;\n      if (typeof query !== "string" || query.length > 100 ||\n          Array.from(query).some','      if (typeof data.query !== "string" || data.query.length > 100 ||\n          Array.from(data.query).some');
 s=replaceOnce(s,"p_token:token,p_query:query,","p_token:token,p_query:data.query,");
 files["index.ts"]=s;
 files["rpc-errors.ts"]=files["rpc-errors.ts"].replace(/;details\?:string\}\) \{\n  if\(error.code==="P0001"[\s\S]*?  const status=rpcErrorStatus\(error\);/,"}) {\n  const status=rpcErrorStatus(error);");
 for(const [name,hash] of Object.entries(manifest.gateway_baseline.files))if(blob(files[name])!==hash)throw Error("Cannot reconstruct exact v19 rollback source: "+name);
 return files;
}
const sql3=assembleSql("e3"),sql4=assembleSql("e4");
const gw3=selectGateway("e3"),gw4=selectGateway("e4"),baseline=recoverBaseline(gw4);
for(const [name,text] of Object.entries(recoverBaseline(gw3)))if(text!==baseline[name])throw Error("Rollback reconstruction differs");
for(const [phase,sql] of [["e3",sql3],["e4",sql4]]){
 add(phase+"/migration.sql",sql);
 add(phase+"/rehearsal.sql","BEGIN;\n"+sql+"\nROLLBACK;\n");
}
add("combined-rehearsal.sql","BEGIN;\n"+sql3+"\n"+sql4+"\nROLLBACK;\n");
for(const [phase,files] of [["e3",gw3],["e4",gw4],["rollback-v19",baseline]]){
 for(const [name,text] of Object.entries(files))add(phase+"/gateway/"+name,text);
 add(phase+"/gateway-config.json",JSON.stringify({verify_jwt:false,entrypoint:"index.ts"},null,2)+"\n");
}
add("manifest.json",JSON.stringify(manifest,null,2)+"\n");
add("README.txt","PREPARATION ONLY. No deployment approval. E4 migration requires accepted E3. SQL files are not registered migrations. Rehearsals must be sent atomically on one connection. Restore v19 source only after assessing DB compatibility. Never reverse schema by dropping populated tables.\n");
const sums=[...paths].sort(([a],[b])=>a.localeCompare(b)).map(([path,data])=>sha(data)+"  "+path).join("\n")+"\n";
add("SHA256SUMS",sums);
mkdirSync(out,{recursive:false});
for(const [path,data] of paths){
 const file=join(out,path);mkdirSync(resolve(file,".."),{recursive:true});writeFileSync(file,data,{flag:"wx"});
}
console.log("Prepared offline package: "+out+" ("+paths.size+" files). E3: 7 SQL / 15 routes; E4: 7 SQL / 19 routes. Exact v19 rollback verified.");
