#!/usr/bin/env node
// Assemble a verified backend candidate from current bytes, without Git history.
// No network, database access, migration registration or deployment.
import {createHash} from "node:crypto";
import {readFileSync,writeFileSync,mkdirSync,existsSync,realpathSync,lstatSync,rmSync} from "node:fs";
import {join,resolve,relative} from "node:path";
import {verifyVercelConfig} from "./verify-preview-vercel-config.mjs";
const root=realpathSync(process.cwd());
const allowVercelNormalized=process.argv.length===4&&process.argv[3]==="--vercel-normalized-config";
if(process.argv.length!==3&&!allowVercelNormalized)throw Error("Usage: node scripts/prepare-preview-backend-candidate.mjs NEW_OUTPUT_DIRECTORY [--vercel-normalized-config]");
const out=resolve(process.argv[2]);
if(existsSync(out)||out===root)throw Error("Choose a fresh output directory");
const digest=(bytes,algo="sha256")=>createHash(algo).update(bytes).digest("hex");
const blob=bytes=>createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");
const isPin=h=>typeof h==="string"&&/^[a-f0-9]{40}$/.test(h);
function read(path){
 if(typeof path!=="string"||!path||path.split("/").some(p=>!p||p===".."||p===".")||! /^[A-Za-z0-9_./-]+$/.test(path))throw Error("Invalid path "+path);
 const full=join(root,path);
 if(realpathSync(full)!==full||!lstatSync(full).isFile())throw Error("Non-regular source "+path);
 return readFileSync(full);
}
function pinned(path,h){
 const b=read(path);
 if(!isPin(h)||blob(b)!==h)throw Error("Source pin mismatch "+path);
 return b;
}
const currentPath="docs/release/PREVIEW_E3_E6_BACKEND_CANDIDATE.json";
const m=JSON.parse(read(currentPath).toString("utf8"));
if(m.version!==1||m.deployment_authorized!==false||m.accepted!==false||m.target.branch!=="preview"||m.target.project_ref!=="viyntuqohngjqdtdlnhg"||m.target.migration_count!==28||m.target.last_migration!=="20261207111909"||m.target.gateway_version!==19||m.target.verify_jwt!==false||!isPin(m.frontend_source_commit))throw Error("Invalid release boundary");
const refs=["docs/release/PREVIEW_E3_E6_RELEASE_CANDIDATE.json","docs/release/PREVIEW_E3_E6_REHEARSAL.json","docs/release/PREVIEW_E3_E4_MANIFEST.json"];
if(m.reference_manifests.map(x=>x.path).join(",")!==refs.join(","))throw Error("Reference manifest inventory changed");
const refBytes=m.reference_manifests.map(x=>pinned(x.path,x.blob));
const [old,sql,e4]=refBytes.map(b=>JSON.parse(b.toString("utf8")));
if(old.target.project_ref!==m.target.project_ref||old.target.last_migration!==m.target.last_migration||old.target.gateway_bundle_sha256!==m.target.gateway_bundle_sha256||e4.gateway_baseline.bundle_sha256!==m.target.gateway_bundle_sha256||sql.baseline.project_ref!==m.target.project_ref||sql.baseline.migration_count!==m.target.migration_count||sql.baseline.last_migration!==m.target.last_migration)throw Error("Baseline drift");
const frontPaths=["src/lib/api/requests.ts","src/lib/api/analytics-reports.ts","src/lib/analytics-export.ts","src/components/analytics/report-builder.tsx","src/lib/api/system-settings.ts","vercel.json","package.json","bun.lock"];
if(m.frontend_pins.map(p=>p.path).join(",")!==frontPaths.join(","))throw Error("Frontend pin inventory");
for(const p of [...m.frontend_pins,...old.frontend.guard_files]){
 if(p.path==="vercel.json"){
  const bytes=read(p.path);
  if(!verifyVercelConfig(bytes,p.blob,allowVercelNormalized))throw Error("Source pin mismatch "+p.path);
  if(blob(bytes)!==p.blob)console.log("VERCEL_CONFIG_NORMALIZED_EQUIVALENT "+blob(bytes)+" -> "+p.blob);
 }else pinned(p.path,p.blob);
}
if(!read("src/lib/api/organization.ts").toString("utf8").includes("employeeOnboardingEnabled:boolean=false"))throw Error("Employee lifecycle UI not disabled");
const entries=new Map();
function add(path,b){
 if(entries.has(path))throw Error("Duplicate output "+path);
 entries.set(path,Buffer.isBuffer(b)?b:Buffer.from(b));
}
const gatewayRoot="supabase/functions/crm-gateway/";
const names=Object.keys(old.gateway.source_blobs).sort();
if(names.length!==13||names.join(",")!==[...Object.keys(e4.e4.gateway.source_blobs),"analytics-routes.ts"].sort().join(","))throw Error("Gateway inventory changed");
const gw=Object.fromEntries(names.map(name=>{
 if(!/^[a-z0-9-]+\.ts$/.test(name))throw Error("Invalid Gateway filename");
 return [name,pinned(gatewayRoot+name,old.gateway.source_blobs[name])];
}));
for(const [name,h] of Object.entries(e4.e4.gateway.source_blobs))if(name!=="index.ts"&&blob(gw[name])!==h)throw Error("Existing E4 dependency drift");
function cut(s,a,b){
 const start=s.indexOf(a),end=s.indexOf(b,start);
 if(start<0||end<=start||s.indexOf(a,start+1)>=0||s.indexOf(b,end+1)>=0)throw Error("Gateway route boundary drift");
 return s.slice(0,start)+s.slice(end);
}
const selected=cut(gw["index.ts"].toString("utf8"),"    // Owner-bound account lifecycle.",'    if (op === "crm_org_get"');
const imp='import { handleAnalyticsRoute } from "./analytics-routes.ts";\n';
const reduced=cut(selected,"    // E5 module availability and E6 bounded read-only analytics.",'    if (op === "crm_role_admin_get"');
if(reduced.split(imp).length!==2||blob(Buffer.from(reduced.replace(imp,"")))!==old.gateway.e4_selected_index_blob||old.gateway.e4_selected_index_blob!==e4.e4.gateway.selected_index_blob)throw Error("E4 reduction mismatch");
gw["index.ts"]=Buffer.from(selected);
if(blob(gw["index.ts"])!==m.selected_gateway_index_blob)throw Error("Selected Gateway differs from tested blob");
for(const [name,b] of Object.entries(gw)){
 const s=b.toString("utf8");
 if(/\bcrm_employee_(?:create|active_set)\b/.test(s))throw Error("Excluded employee route "+name);
 for(const match of s.matchAll(/(?:from\s+|import\s+)["']\.\/([a-z0-9-]+\.ts)["']/g))if(!Object.hasOwn(gw,match[1]))throw Error("Missing dependency "+match[1]);
 add("gateway/"+name,b);
}
function ops(name,count){
 const list=gw[name].toString("utf8").match(/const operations=new Set\(\[([\s\S]*?)\]\)/)?.[1];
 if(!list)throw Error("Missing operation list");
 const rows=[...list.matchAll(/"([^"]+)"/g)].map(x=>x[1]);
 if(rows.length!==count||new Set(rows).size!==count)throw Error("Operation count "+name);
 return rows;
}
const wip=ops("wip-routes.ts",19),analytics=ops("analytics-routes.ts",15);
const settings=["crm_module_availability_get","crm_module_admin_get","crm_module_admin_set","crm_system_settings_get","crm_system_settings_admin_get","crm_system_settings_save","crm_admin_audit_list"];
if(new Set([...wip,...analytics,...settings]).size!==41||settings.some(op=>!selected.includes('"'+op+'"')))throw Error("Operation inventory mismatch");
const config=pinned("supabase/config.toml",old.gateway.config_blob).toString("utf8");
if(!/\[functions\.crm-gateway\]\s*\nverify_jwt\s*=\s*false\b/.test(config))throw Error("Gateway configuration drift");
add("gateway-config.json",JSON.stringify({verify_jwt:false,entrypoint:"index.ts"},null,2)+"\n");
if(sql.version!==1||sql.phases.map(p=>p.phase).join(",")!=="e3,e4,e5,e6")throw Error("SQL order drift");
const plan=[],parts=[],seen=new Set();
for(const [i,phase] of sql.phases.entries()){
 if(phase.sql.length!==[7,7,3,7][i]||!isPin(phase.source))throw Error("Phase count");
 for(const p of phase.sql){
  if(!new RegExp("^docs/"+phase.phase+"/[a-z0-9-]+\\.candidate\\.sql$").test(p.path)||seen.has(p.path))throw Error("Invalid candidate path");
  seen.add(p.path);
  const bytes=pinned(p.path,p.blob),text=bytes.toString("utf8");
  if(/^\s*(BEGIN|COMMIT|ROLLBACK);\s*$/im.test(text)||/^\s*\\/m.test(text))throw Error("Unexpected transaction or psql directive");
  const dest="candidate-sql/"+phase.phase+"/"+p.path.split("/").at(-1);
  add(dest,bytes);
  plan.push({order:plan.length+1,phase:phase.phase,path:dest,source:phase.source,git_blob:p.blob,sha256:digest(bytes)});
  parts.push("-- "+p.path+" @ "+phase.source+" / "+p.blob+"\n"+text.trimEnd()+"\n");
 }
}
const fixture=sql.functional_fixture;
if(fixture.path!=="docs/e6/preview-auth-rehearsal.sql"||fixture.requires_empty_preview!==true)throw Error("Fixture boundary");
const fixtureText=pinned(fixture.path,fixture.blob).toString("utf8");
if(/^\s*(BEGIN|COMMIT|ROLLBACK);\s*$/im.test(fixtureText)||/^\s*\\/m.test(fixtureText))throw Error("Unexpected fixture transaction control");
const checks="DO $check$ BEGIN IF to_regclass('private.crm_analytics_library') IS NULL OR to_regclass('private.crm_analytics_reports') IS NULL THEN RAISE EXCEPTION 'Missing E6 tables';END IF; IF NOT has_function_privilege('service_role','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('anon','public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,text)','EXECUTE') THEN RAISE EXCEPTION 'E6 ACL';END IF; IF has_function_privilege('service_role','private.crm_report_flow_drilldown(text,uuid,tstzrange,uuid,text,jsonb,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Private helper ACL';END IF; END $check$;\n";
const head="BEGIN;\nSET LOCAL lock_timeout='3s'; SET LOCAL statement_timeout='90s';\n"+parts.join("\n")+"\n"+checks;
add("rehearsal/schema.sql",head+"ROLLBACK;\nSELECT true AS combined_e3_e6_rehearsal_passed;\n");
add("rehearsal/authorization.sql",head+"\n"+fixtureText+"\nROLLBACK;\nSELECT true AS real_role_analytics_rehearsal_passed;\n");
add("release-plan.json",JSON.stringify({target:m.target,frontend_source_commit:m.frontend_source_commit,frontend_pins:m.frontend_pins,frontend_archive_included:false,deployment_authorized:false,accepted:false,selected_gateway_index_blob:m.selected_gateway_index_blob,operation_inventory:{wip,analytics,settings},candidates:plan},null,2)+"\n");
add("README.txt","BACKEND CANDIDATE ONLY. No deployment approval. The 24 SQL candidates are not registered migrations. Rehearsals roll back; use one authorized Preview/disposable connection, authorization rehearsal requires empty canonical tables. Frontend is referenced by reviewed Git commit, not archived here. Historical release assembler and v19 contingency source reconstruction are separate and remain unverified in a complete checkout. Never use Production.\n");
add("source-pins.json",read(currentPath));
for(let i=0;i<refs.length;i++)add("reference/"+refs[i].split("/").at(-1),refBytes[i]);
const sums=[...entries].sort(([a],[b])=>a.localeCompare(b)).map(([p,b])=>digest(b)+"  "+p).join("\n")+"\n";
add("SHA256SUMS",sums);
mkdirSync(out,{recursive:false});
try{
 for(const [path,b] of entries){const file=join(out,path);mkdirSync(resolve(file,".."),{recursive:true});writeFileSync(file,b,{flag:"wx"});}
 console.log("BACKEND_CANDIDATE_OK candidates="+plan.length+" gateway="+names.length+" files="+entries.size+" selected="+m.selected_gateway_index_blob);
}catch(e){rmSync(out,{recursive:true,force:true});throw e;}
