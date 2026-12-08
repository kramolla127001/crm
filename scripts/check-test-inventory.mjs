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
// Check the explicit psql entrypoints and recursively follow spec includes.
// This verifies wiring, not whether the SQL or assertions pass.
const workflow=readFileSync(resolve(root,".github/workflows/verify.yml"),"utf8");
const reached=new Set();
function visitSpec(path){
 if(reached.has(path))return;
 reached.add(path);
 const text=readFileSync(resolve(root,path),"utf8");
 for(const match of text.matchAll(/^\\ir\s+([^\s]+\.spec\.sql)\s*$/gm)){
  visitSpec(relative(root,resolve(root,path,"..",match[1])).replaceAll("\\","/"));
 }
}
for(const match of workflow.matchAll(/-f \/tmp\/(e\d+\/[a-z0-9-]+\.spec\.sql)/g))visitSpec("docs/"+match[1]);
const unwired=actual.sql.filter(path=>!reached.has(path));
if(unwired.length){console.error("SQL suites not reached by CI:",unwired);process.exitCode=1;}
if(!process.exitCode)console.log("All listed suites accounted for; SQL suites wired; no exclusions applied.");
