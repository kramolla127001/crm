#!/usr/bin/env node
// Offline source integrity check for the current Board-first Preview only.
import {createHash} from "node:crypto";
import {readFileSync,readdirSync,lstatSync,realpathSync} from "node:fs";
import {resolve,join} from "node:path";
import {verifyVercelConfig} from "./verify-preview-vercel-config.mjs";
const root=realpathSync(process.cwd());
const normalized=process.argv.length===3&&process.argv[2]==="--vercel-normalized-config";
if(process.argv.length!==2&&!normalized)throw Error("Unexpected arguments");
const manifest=JSON.parse(readFileSync(join(root,"docs/release/PREVIEW_BOARD_FIRST_SOURCE_PINS.json"),"utf8"));
if(manifest.version!==1||manifest.target?.branch!=="preview"||manifest.target?.project_ref!=="viyntuqohngjqdtdlnhg"||manifest.historical_release_approved!==false||!Array.isArray(manifest.pins))throw Error("Invalid preview boundary");
const hash=b=>createHash("sha1").update("blob "+b.length+"\0").update(b).digest("hex");
const seen=new Set(),gateway="supabase/functions/crm-gateway/";
const required=["supabase/config.toml","package.json","bun.lock","vercel.json","src/lib/api/requests.ts","src/lib/api/canonical-boards.ts","src/lib/api/processes.ts","src/routes/_app.canonical-boards.tsx","src/routes/_app.requests.tsx","src/components/boards/request-board-workspace.tsx","src/components/layout/app-sidebar.tsx","src/test/request-workspace.test.ts",".github/workflows/verify.yml","src/components/boards/primary-board-designer.tsx","src/components/boards/board-saved-views.tsx","src/components/boards/board-view-assignments.tsx","src/components/boards/board-graph-canvas.tsx","src/test/board-views-ui.test.tsx","src/test/board-views.test.ts","docs/release/PREVIEW_E3_E6_RELEASE_CANDIDATE.json","docs/release/PREVIEW_E3_E6_REHEARSAL.json","docs/release/PREVIEW_E3_E4_MANIFEST.json","docs/release/PREVIEW_E3_E6_BACKEND_CANDIDATE.json",...readdirSync(join(root,gateway)).filter(n=>n.endsWith(".ts")).map(n=>gateway+n),...readdirSync(join(root,"docs/sql")).filter(n=>/^board_(first_|view_|cards_priority).*\.sql$/.test(n)).map(n=>"docs/sql/"+n)];
for(const p of manifest.pins){
 if(typeof p.path!=="string"||! /^[A-Za-z0-9_./$-]+$/.test(p.path)||p.path.split("/").some(s=>!s||s==="."||s==="..")||seen.has(p.path)||! /^[a-f0-9]{40}$/.test(p.blob))throw Error("Invalid or duplicate pin");
 seen.add(p.path);
 const file=resolve(root,p.path);
 if(realpathSync(file)!==file||!lstatSync(file).isFile())throw Error("Non-regular source "+p.path);
 const bytes=readFileSync(file);
 if(p.path==="vercel.json"? !verifyVercelConfig(bytes,p.blob,normalized):hash(bytes)!==p.blob)throw Error("Current source pin mismatch "+p.path);
}
// The source inventory covers every runtime source, public asset, build
// script and Edge Function source. Existing historical test pins stay intact.
// No generated build output or environment secrets are included.
const coverageRoots=["src","public","scripts","supabase/functions"];
const coverageFiles=["bunfig.toml","tsconfig.json","vite.config.ts","vitest.config.ts","eslint.config.js","components.json"];
function requireTree(relative){
 if(relative==="src/test")return;
 const full=resolve(root,relative);
 const info=lstatSync(full);
 if(info.isSymbolicLink()||realpathSync(full)!==full)throw Error("Unexpected linked source "+relative);
 if(info.isDirectory()){
  for(const name of readdirSync(full))requireTree(relative+"/"+name);
 }else if(info.isFile()){
  if(!seen.has(relative))throw Error("Missing source coverage pin "+relative);
 }else throw Error("Unexpected source entry "+relative);
}
for(const p of [...coverageRoots,...coverageFiles])requireTree(p);
for(const p of required)if(!seen.has(p))throw Error("Missing required pin "+p);
// A recorded migration ledger must map one-to-one to pinned SQL sources.
// This is an offline source check only; it never queries or mutates a database.
const ledgerPath="docs/release/PREVIEW_BOARD_FIRST_MIGRATION_LEDGER.json";
if(!seen.has(ledgerPath))throw Error("Missing migration ledger pin");
const ledger=JSON.parse(readFileSync(join(root,ledgerPath),"utf8"));
if(ledger.version!==1||ledger.target?.branch!==manifest.target.branch||ledger.target?.project_ref!==manifest.target.project_ref||ledger.historical_replay_approved!==false||ledger.production_approved!==false||!Array.isArray(ledger.migrations)||!ledger.migrations.length)throw Error("Invalid migration ledger boundary");
const pinByPath=new Map(manifest.pins.map(p=>[p.path,p.blob]));
const migrationNames=new Set(),migrationPaths=new Set();let previousVersion="";
for(const m of ledger.migrations){
 if(!/^[0-9]{14}$/.test(m.version)||m.version<=previousVersion||!/^(board_first_[a-z0-9_]+|board_view_[a-z0-9_]+|board_cards_priority)$/.test(m.name)||migrationNames.has(m.name)||m.path!=="docs/sql/"+m.name+".sql"||pinByPath.get(m.path)!==m.blob||!m.blob)throw Error("Invalid recorded migration mapping");
 previousVersion=m.version;migrationNames.add(m.name);migrationPaths.add(m.path);
}
for(const p of required.filter(p=>p.startsWith("docs/sql/")&&/^board_(first_|view_|cards_priority).*\.sql$/.test(p.slice("docs/sql/".length))))if(!migrationPaths.has(p))throw Error("Migration source missing from ledger "+p);

// The separately approved lifecycle must be present in the recorded ledger.
const lifecyclePath="docs/sql/board_first_employee_lifecycle.sql";
for(const p of ["src/lib/api/organization.ts","docs/e1/employee-onboarding.candidate.sql",lifecyclePath,"scripts/verify-board-first-preview.mjs"])
 if(!seen.has(p))throw Error("Missing lifecycle source pin "+p);
if(!migrationNames.has("board_first_employee_lifecycle")||pinByPath.get(lifecyclePath)!==pinByPath.get("docs/e1/employee-onboarding.candidate.sql"))throw Error("Employee lifecycle migration/source mismatch");
const lifecycleClient=readFileSync(join(root,"src/lib/api/organization.ts"),"utf8");
const lifecycleGateway=readFileSync(join(root,gateway,"index.ts"),"utf8");
if(!lifecycleClient.includes("employeeOnboardingEnabled:boolean=true")||
 !lifecycleGateway.includes('admin.rpc("local_crm_employee_create",')||
 !lifecycleGateway.includes('admin.rpc("local_crm_employee_active_set",')||
 !lifecycleGateway.includes('if (op === "register") return respond({ error: "Самостоятельная регистрация отключена" }, 403);')||
 lifecycleGateway.includes('Создание и изменение активности сотрудников пока не подключены.')||
 !migrationNames.has("board_first_employee_admin_completion")||
 !lifecycleGateway.includes('admin.rpc("local_crm_employee_password_reset",'))
 throw Error("Employee lifecycle source integration mismatch");
// Canonical route names are a source contract, including long board operations.
// This is static source consistency, not a functional request or a test.
const canonicalRouteSources=["index.ts","wip-routes.ts","analytics-routes.ts","stylist-library.ts"]
 .map(p=>readFileSync(join(root,gateway,p),"utf8")).join("\n");
const routeNames=s=>Array.from(s.matchAll(/["'](crm_[a-z_]+)["']/g),m=>m[1]);
const serverNames=new Set(routeNames(canonicalRouteSources));
const canonicalApis=["requests","canonical-boards","wip","organization","processes","personal-permissions","admin-delegation","analytics-reports","analytics-library","canonical-analytics","system-settings","admin-audit"];
if(!lifecycleGateway.includes('!/^[a-z_]{2,64}$/.test(body.op)')||
 !lifecycleGateway.includes('if(op.startsWith("crm_"))return respond('))throw Error("Canonical operation routing boundary mismatch");
for(const name of canonicalApis){
 const file="src/lib/api/"+name+".ts";
 for(const op of routeNames(readFileSync(join(root,file),"utf8"))){
  if(op.length>64||!serverNames.has(op))throw Error("Unmapped canonical operation "+op+" in "+file);
 }
}
console.log("BOARD_FIRST_PREVIEW_PINS_OK count="+seen.size+"; historical release not approved");
