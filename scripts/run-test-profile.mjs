#!/usr/bin/env node
// Developer convenience only. The default CI command still runs every suite.
import {spawnSync} from "node:child_process";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
const root=resolve(import.meta.dirname,"..");
const profile=process.argv[2];
if(!["canonical","legacy","all"].includes(profile))throw Error("Usage: node scripts/run-test-profile.mjs canonical|legacy|all");
const check=spawnSync(process.execPath,[resolve(root,"scripts/check-test-inventory.mjs")],{cwd:root,stdio:"inherit"});
if(check.status!==0)process.exit(check.status??1);
const inventory=JSON.parse(readFileSync(resolve(root,"docs/quality/TEST_INVENTORY.json"),"utf8"));
const paths=inventory.frontend.filter(row=>profile==="all"||(profile==="legacy"?row.group==="legacy-transition":row.group==="canonical"||row.group==="shared-or-mixed")).map(row=>row.path);
if(!paths.length)throw Error("No tests selected");
console.log("Vitest profile "+profile+": "+paths.length+" test files. SQL and Deno are separate CI gates.");
const result=spawnSync("bun",["run","test",...paths],{cwd:root,stdio:"inherit",shell:false});
if(result.error)console.error(result.error.message);
process.exit(result.status??1);
