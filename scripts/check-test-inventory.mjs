#!/usr/bin/env node
import {readFileSync,readdirSync} from "node:fs";
import {resolve,relative} from "node:path";
const root=resolve(import.meta.dirname,"..");
const inventory=JSON.parse(readFileSync(resolve(root,"docs/quality/TEST_INVENTORY.json"),"utf8"));
function walk(dir){return readdirSync(dir,{withFileTypes:true}).flatMap(e=>e.isDirectory()?walk(resolve(dir,e.name)):[relative(root,resolve(dir,e.name)).replaceAll("\\","/")]);}
const actual={frontend:walk(resolve(root,"src")).filter(p=>/\.(test|spec)\.tsx?$/.test(p)),sql:walk(resolve(root,"docs")).filter(p=>/\.spec\.sql$/.test(p))};
actual.other=[...walk(resolve(root,"docs")),...walk(resolve(root,"scripts"))].filter(p=>/\.deno\.test\.ts$|\.test\.mjs$/.test(p));
for(const kind of ["frontend","sql","other"]){
 const rows=inventory[kind];
 const paths=rows.map(x=>x.path);
 const missing=actual[kind].filter(p=>!paths.includes(p));
 const removed=paths.filter(p=>!actual[kind].includes(p));
 if(missing.length||removed.length||new Set(paths).size!==paths.length||rows.some(x=>x.status!=="retain")){
  console.error(kind+": inventory mismatch; review rather than silently exclude tests.",{missing,removed});
  process.exitCode=1;
 }
 const groups={};
 for(const row of rows)groups[row.group]=(groups[row.group]??0)+1;
 console.log(kind,groups);
}
if(!process.exitCode)console.log("All listed suites accounted for; no exclusions applied.");
