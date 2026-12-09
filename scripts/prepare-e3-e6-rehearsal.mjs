#!/usr/bin/env node
// Offline assembly only. Does not access Supabase or run any SQL.
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFileSync,writeFileSync,mkdirSync,existsSync} from "node:fs";
import {join,resolve} from "node:path";
const root=execFileSync("git",["rev-parse","--show-toplevel"],{encoding:"utf8"}).trim();
const manifest=JSON.parse(readFileSync(join(root,"docs/release/PREVIEW_E3_E6_REHEARSAL.json"),"utf8"));
const out=resolve(process.argv[2]??join(root,".rehearsal-e3-e6"));
if(existsSync(out))throw Error("Choose a fresh output directory.");
if(manifest.version!==1||manifest.phases.map(p=>p.phase).join(",")!=="e3,e4,e5,e6")throw Error("Unexpected phase order.");
const expected=[7,7,3,7],seen=new Set(),parts=[];
const sha=s=>createHash("sha256").update(s).digest("hex");
for(const [i,p] of manifest.phases.entries()){
 if(!/^[a-f0-9]{40}$/.test(p.source)||p.sql.length!==expected[i])throw Error("Invalid phase pin: "+p.phase);
 for(const row of p.sql){
  if(!new RegExp("^docs/"+p.phase+"/[a-z0-9-]+\\.candidate\\.sql$").test(row.path)||seen.has(row.path)||!/^[a-f0-9]{40}$/.test(row.blob))throw Error("Invalid candidate: "+row.path);
  seen.add(row.path);
  const bytes=execFileSync("git",["show",p.source+":"+row.path],{cwd:root,maxBuffer:16*1024*1024});
  const digest=createHash("sha1").update("blob "+bytes.length+"\0").update(bytes).digest("hex");
  if(digest!==row.blob)throw Error("Git blob mismatch: "+row.path);
  const sql=bytes.toString("utf8");
  if(/^\s*(BEGIN|COMMIT|ROLLBACK);\s*$/m.test(sql)||/^\\/m.test(sql))throw Error("Unexpected transaction control or psql directive: "+row.path);
  parts.push("-- "+row.path+" @ "+p.source+" / "+row.blob+"\n"+sql.trimEnd()+"\n");
 }
}
const checks="DO $check$ BEGIN IF to_regclass('private.crm_analytics_library') IS NULL OR to_regclass('private.crm_analytics_reports') IS NULL THEN RAISE EXCEPTION 'Missing E6 tables';END IF; IF NOT has_function_privilege('service_role','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('authenticated','public.local_crm_report_drilldown(text,jsonb,text,text,jsonb,text)','EXECUTE') OR has_function_privilege('anon','public.local_crm_analytics_library_drilldown(text,uuid,bigint,text,jsonb,date,date,text,text,jsonb,text)','EXECUTE') THEN RAISE EXCEPTION 'E6 ACL';END IF; IF has_function_privilege('service_role','private.crm_report_flow_drilldown(text,uuid,tstzrange,uuid,text,jsonb,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Private helper ACL';END IF; END $check$;\n";
const fixture=manifest.functional_fixture;
if(!fixture||fixture.path!=="docs/e6/preview-auth-rehearsal.sql"||fixture.requires_empty_preview!==true||!(/^[a-f0-9]{40}$/).test(fixture.source)||!(/^[a-f0-9]{40}$/).test(fixture.blob))throw Error("Invalid authorization rehearsal pin.");
const fixtureBytes=execFileSync("git",["show",fixture.source+":"+fixture.path],{cwd:root,maxBuffer:16*1024*1024});
if(createHash("sha1").update("blob "+fixtureBytes.length+"\0").update(fixtureBytes).digest("hex")!==fixture.blob)throw Error("Authorization fixture blob mismatch.");
const fixtureSql=fixtureBytes.toString("utf8");
if(/^\s*(BEGIN|COMMIT|ROLLBACK);\s*$/m.test(fixtureSql)||/^\\/m.test(fixtureSql))throw Error("Unexpected fixture transaction control.");
const files={
 "authorization-rehearsal.sql":"BEGIN;\nSET LOCAL lock_timeout='3s'; SET LOCAL statement_timeout='90s';\n"+parts.join("\n")+"\n"+checks+"\n"+fixtureSql+"\nROLLBACK;\nSELECT true AS real_role_analytics_rehearsal_passed;\n",
 "rehearsal.sql":"BEGIN;\nSET LOCAL lock_timeout='3s'; SET LOCAL statement_timeout='90s';\n"+parts.join("\n")+"\n"+checks+"ROLLBACK;\nSELECT true AS combined_e3_e6_rehearsal_passed;\n",
 "manifest.json":JSON.stringify(manifest,null,2)+"\n",
 "README.txt":"OFFLINE REHEARSAL ONLY. Do not apply as a migration. Execute on a single connection in an authorized disposable/Preview environment, never Production. Stop on first SQL error. Verify baseline first and confirm rollback independently. rehearsal.sql checks schema compatibility; authorization-rehearsal.sql additionally inserts rollback-only synthetic users, roles and requests through fixture SQL and calls the real RPCs. The latter requires an empty canonical request/event baseline and empty candidate library/report tables. Never run either in Production. Neither constitutes full functional acceptance or deployment approval.\n"
};
mkdirSync(out,{recursive:false});
for(const [name,data] of Object.entries(files))writeFileSync(join(out,name),data,{flag:"wx"});
writeFileSync(join(out,"SHA256SUMS"),Object.entries(files).map(([name,data])=>sha(data)+"  "+name).join("\n")+"\n",{flag:"wx"});
console.log("Prepared "+parts.length+" pinned candidates, rollback rehearsal only: "+out);
