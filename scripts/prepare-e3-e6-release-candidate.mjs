#!/usr/bin/env node
// Offline source preparation only. No credentials, DB changes or deployment.
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFileSync,writeFileSync,mkdirSync,existsSync,readdirSync,lstatSync,rmSync} from "node:fs";
import {join,resolve,relative} from "node:path";
const root=execFileSync("git",["rev-parse","--show-toplevel"],{encoding:"utf8"}).trim();
const m=JSON.parse(readFileSync(join(root,"docs/release/PREVIEW_E3_E6_RELEASE_CANDIDATE.json"),"utf8"));
const out=resolve(process.argv[2]??join(root,".release-candidate-e3-e6"));
if(existsSync(out))throw Error("Choose a fresh output directory");
const git=(args,opts={})=>execFileSync("git",args,{cwd:root,maxBuffer:128*1024*1024,...opts});
const hash=(v,algo="sha256")=>createHash(algo).update(v).digest("hex");
const blob=v=>createHash("sha1").update("blob "+v.length+"\0").update(v).digest("hex");
const pin=v=>typeof v==="string"&&/^[a-f0-9]{40}$/.test(v);
function readAt(ref,path,expected){
 if(!pin(ref)||!pin(expected)||path.includes("..")||path.startsWith("/"))throw Error("Invalid source pin: "+path);
 const data=git(["show",ref+":"+path]);
 if(blob(data)!==expected)throw Error("Pinned blob mismatch: "+path);
 return data;
}
function sliceOut(s,a,b){
 const start=s.indexOf(a),end=s.indexOf(b,start);
 if(start<0||end<=start||s.indexOf(a,start+1)>=0||s.indexOf(b,end+1)>=0)throw Error("Unexpected route boundary");
 return s.slice(0,start)+s.slice(end);
}
function removeOnce(s,a){
 if(s.split(a).length!==2)throw Error("Unexpected import boundary");
 return s.replace(a,"");
}
if(m.version!==1||m.deployment_authorized!==false||m.evidence.accepted!==false||!pin(m.source)||m.target.branch!=="preview"||m.target.project_ref!=="viyntuqohngjqdtdlnhg"||m.target.migration_count!==28||m.target.gateway_version!==19||m.target.verify_jwt!==false)throw Error("Release boundary changed");
const toolPaths=["docs/release/PREVIEW_E3_E4_MANIFEST.json","docs/release/PREVIEW_E3_E6_REHEARSAL.json","scripts/prepare-e3-e6-rehearsal.mjs","scripts/prepare-preview-release.mjs"];
if(m.source_pins.map(p=>p.path).join(",")!==toolPaths.join(","))throw Error("Invalid tool inventory");
for(const p of m.source_pins){
 const bytes=readAt(m.source,p.path,p.blob);
 if(!bytes.equals(readFileSync(join(root,p.path))))throw Error("Working tool drift: "+p.path);
}
const e4=JSON.parse(readFileSync(join(root,toolPaths[0]),"utf8"));
const rehearsal=JSON.parse(readFileSync(join(root,toolPaths[1]),"utf8"));
if(rehearsal.baseline.project_ref!==m.target.project_ref||rehearsal.baseline.last_migration!==m.target.last_migration||e4.gateway_baseline.bundle_sha256!==m.target.gateway_bundle_sha256||e4.e4.source!==m.gateway.e4_source||e4.e4.gateway.selected_index_blob!==m.gateway.e4_selected_index_blob)throw Error("Baseline evidence mismatch");
const files=Object.fromEntries(Object.entries(m.gateway.source_blobs).map(([name,h])=>{
 if(!/^[a-z0-9-]+\.ts$/.test(name))throw Error("Invalid Gateway filename");
 return [name,readAt(m.source,"supabase/functions/crm-gateway/"+name,h)];
}));
const expectedNames=[...Object.keys(e4.e4.gateway.source_blobs),"analytics-routes.ts"].sort();
if(Object.keys(files).sort().join(",")!==expectedNames.join(",")||expectedNames.length!==13)throw Error("Gateway file inventory changed");
for(const [name,h] of Object.entries(e4.e4.gateway.source_blobs))if(name!=="index.ts"&&blob(files[name])!==h)throw Error("Unexpected existing Gateway dependency change: "+name);
const selected=sliceOut(files["index.ts"].toString("utf8"),"    // Owner-bound account lifecycle.",'    if (op === "crm_org_get"');
const reduced=removeOnce(sliceOut(selected,"    // E5 module availability and E6 bounded read-only analytics.",'    if (op === "crm_role_admin_get"'),'import { handleAnalyticsRoute } from "./analytics-routes.ts";\n');
if(blob(Buffer.from(reduced))!==m.gateway.e4_selected_index_blob)throw Error("E5/E6 Gateway delta does not reduce to exact selective E4");
files["index.ts"]=Buffer.from(selected);
if(Object.values(files).some(s=>/\bcrm_employee_(?:create|active_set)\b/.test(s.toString("utf8"))))throw Error("Excluded employee lifecycle route present");
function routeNames(src){
 const body=src.toString("utf8").match(/const operations=new Set\(\[([\s\S]*?)\]\)/)?.[1];
 if(!body)throw Error("Missing fixed route list");
 const names=[...body.matchAll(/"([^"]+)"/g)].map(x=>x[1]);
 if(new Set(names).size!==names.length)throw Error("Duplicate route");
 return names;
}
const wip=routeNames(files["wip-routes.ts"]),analytics=routeNames(files["analytics-routes.ts"]);
if(wip.length!==19||analytics.length!==15||m.gateway.wip_routes!==19||m.gateway.analytics_routes!==15||new Set([...wip,...analytics]).size!==34)throw Error("Invalid fixed route inventory");
const e5=["crm_module_availability_get","crm_module_admin_get","crm_module_admin_set","crm_system_settings_get","crm_system_settings_admin_get","crm_system_settings_save","crm_admin_audit_list"];
if(m.gateway.e5_routes!==e5.length||e5.some(op=>!selected.includes('"'+op+'"')))throw Error("E5 routes missing");
for(const [name,bytes] of Object.entries(files))for(const match of bytes.toString("utf8").matchAll(/(?:from\s+|import\s+)["']\.\/([a-z0-9-]+\.ts)["']/g))if(!Object.hasOwn(files,match[1]))throw Error("Missing relative dependency: "+name+" -> "+match[1]);
const config=readAt(m.source,"supabase/config.toml",m.gateway.config_blob).toString("utf8");
if(!/\[functions\.crm-gateway\]\s*\nverify_jwt\s*=\s*false\b/.test(config))throw Error("Unexpected session configuration");
if(JSON.stringify(m.frontend.archive_paths)!==JSON.stringify(e4.frontend.archive_paths))throw Error("Unexpected archive scope");
if(m.frontend.guard_files.length!==e4.frontend.guard_files.length)throw Error("Unexpected guard count");
for(const p of m.frontend.guard_files){
 if(!e4.frontend.guard_files.some(x=>x.path===p.path&&x.guard_blob===p.blob))throw Error("Unexpected frontend guard pin");
 readAt(m.source,p.path,p.blob);
}
if(!readAt(m.source,"src/lib/api/organization.ts",m.frontend.guard_files.find(x=>x.path==="src/lib/api/organization.ts").blob).toString("utf8").includes("employeeOnboardingEnabled:boolean=false"))throw Error("Employee lifecycle UI not disabled");
const archive=git(["archive","--format=tar",m.source,...m.frontend.archive_paths]);
mkdirSync(out,{recursive:false});
try{
 const frontend=join(out,"frontend");mkdirSync(frontend);
 execFileSync("tar",["-xf","-","-C",frontend],{input:archive,maxBuffer:128*1024*1024});
 for(const p of m.frontend.guard_files)if(blob(readFileSync(join(frontend,p.path)))!==p.blob)throw Error("Archived frontend guard mismatch");
 const gateway=join(frontend,"supabase/functions/crm-gateway");mkdirSync(gateway,{recursive:true});
 for(const [name,data] of Object.entries(files))writeFileSync(join(gateway,name),data,{flag:"wx"});
 writeFileSync(join(out,"gateway-config.json"),JSON.stringify({verify_jwt:false,entrypoint:"index.ts"},null,2)+"\n",{flag:"wx"});
 // Existing, pinned assemblers verify all 24 SQL blobs and reconstruct v19.
 execFileSync(process.execPath,[join(root,toolPaths[2]),join(out,"sql-rehearsal")],{cwd:root,stdio:"inherit"});
 execFileSync(process.execPath,[join(root,toolPaths[3]),join(out,"e3-e4-baseline")],{cwd:root,stdio:"inherit"});
 // Preserve the reviewed candidates individually; these are not registered migrations.
 for(const phase of rehearsal.phases)for(const p of phase.sql){
  const dest=join(out,"candidate-sql",phase.phase,p.path.split("/").at(-1));
  mkdirSync(resolve(dest,".."),{recursive:true});writeFileSync(dest,readAt(phase.source,p.path,p.blob),{flag:"wx"});
 }
 writeFileSync(join(out,"release-source.json"),JSON.stringify({...m,selected_gateway_index_blob:blob(files["index.ts"]),fixed_routes:{wip,analytics,e5},deployment_authorized:false},null,2)+"\n",{flag:"wx"});
 writeFileSync(join(out,"README.txt"),"OFFLINE CANDIDATE ONLY. No deployment approval. Do not run candidate SQL as untracked migrations. sql-rehearsal is rollback-only. Validate current Preview baseline and full CI, review migration registration/compatibility, obtain owner approval, then coordinate SQL, Gateway and frontend. Do not deploy to Production. Employee lifecycle routes intentionally excluded. Restoring v19 is not a database rollback; assess compatibility first.\n",{flag:"wx"});
 function walk(dir){return readdirSync(dir).flatMap(name=>{const p=join(dir,name),stat=lstatSync(p);if(stat.isSymbolicLink())throw Error("Unexpected symlink in package");if(stat.isDirectory())return walk(p);if(!stat.isFile())throw Error("Unexpected package entry");return [p];});}
 const sums=walk(out).map(path=>({path:relative(out,path).replaceAll("\\","/"),hash:hash(readFileSync(path))})).sort((a,b)=>a.path.localeCompare(b.path));
 if(sums.some(x=>/[\r\n]/.test(x.path)))throw Error("Unexpected package path");
 writeFileSync(join(out,"SHA256SUMS"),sums.map(x=>x.hash+"  "+x.path).join("\n")+"\n",{flag:"wx"});
 console.log("Prepared "+sums.length+" pinned files; 24 SQL candidates; 13 Gateway files; no deployment.");
}catch(error){rmSync(out,{recursive:true,force:true});throw error;}
