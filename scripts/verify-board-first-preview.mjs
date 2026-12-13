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
// The current source package must not accidentally include the excluded
// employee lifecycle dispatch. The candidate is separate from the live release.
for(const p of ["src/lib/api/organization.ts","docs/e1/employee-onboarding.candidate.sql","scripts/verify-board-first-preview.mjs"])
 if(!seen.has(p))throw Error("Missing employee lifecycle boundary pin "+p);
const lifecycleClient=readFileSync(join(root,"src/lib/api/organization.ts"),"utf8");
const lifecycleGateway=readFileSync(join(root,gateway,"index.ts"),"utf8");
if(!lifecycleClient.includes("employeeOnboardingEnabled:boolean=false"))
 throw Error("Employee lifecycle UI must remain disabled");
if(!lifecycleGateway.includes('if (op === "crm_employee_create" || op === "crm_employee_active_set") {\n      return respond({error:"Создание и изменение активности сотрудников пока не подключены.",code:"E5_NOT_AVAILABLE"},503);\n    }'))
 throw Error("Employee lifecycle gateway must explicitly refuse the excluded operations");
if(/\b(?:local_crm_employee_create|local_crm_employee_active_set)\b/.test(lifecycleGateway))
 throw Error("Excluded employee lifecycle RPC dispatch present in Gateway");
console.log("BOARD_FIRST_PREVIEW_PINS_OK count="+seen.size+"; historical release not approved");
