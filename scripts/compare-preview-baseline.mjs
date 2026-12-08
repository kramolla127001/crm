#!/usr/bin/env node
// Compare metadata evidence only. Never connects to a DB or reads backup contents.
import {readFileSync} from "node:fs";
import {fileURLToPath,pathToFileURL} from "node:url";
import {resolve} from "node:path";
export function compareBaseline(expected,observed){
 const issues=[];
 const same=(path,a,b)=>{if(a!==b)issues.push(path);};
 if(!expected||!observed||typeof expected!=="object"||typeof observed!=="object")return ["report"];
 for(const k of ["report_version","server_version","latest_migration","migration_count","migrations_fingerprint","e3_absent","e4_absent"])same(k,expected[k],observed[k]);
 for(const group of ["counts","schema_fingerprints"]){
  const a=expected[group],b=observed[group];
  if(!a||!b||typeof a!=="object"||typeof b!=="object"){issues.push(group);continue;}
  for(const key of new Set([...Object.keys(a),...Object.keys(b)])){
   if(group==="counts"){
    if(!Number.isSafeInteger(a[key])||!Number.isSafeInteger(b[key]))issues.push(group+"."+key);
    else same(group+"."+key,a[key],b[key]);
   }else{
    const x=a[key],y=b[key];
    if(!x||!y||!Number.isSafeInteger(x.count)||!Number.isSafeInteger(y.count)||!(/^[a-f0-9]{64}$/).test(x.sha256)||!(/^[a-f0-9]{64}$/).test(y.sha256)){issues.push(group+"."+key);continue;}
    same(group+"."+key+".count",x.count,y.count);same(group+"."+key+".sha256",x.sha256,y.sha256);
   }
  }
 }
 return [...new Set(issues)];
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 const [observedPath,expectedPath]=process.argv.slice(2);
 if(!observedPath){console.error("Usage: node scripts/compare-preview-baseline.mjs <observed.json> [expected.json]");process.exit(2);}
 try{
  const expected=JSON.parse(readFileSync(expectedPath??fileURLToPath(new URL("../docs/release/PREVIEW_BASELINE_EVIDENCE.json",import.meta.url)),"utf8"));
  const observed=JSON.parse(readFileSync(observedPath,"utf8"));
  const issues=compareBaseline(expected,observed);
  if(issues.length){console.error("Baseline review required; changed/missing metadata: "+issues.join(", "));process.exitCode=1;}
  else console.log("Baseline metadata matches. This is not a data-content or recovery proof.");
 }catch{console.error("Cannot read valid baseline reports.");process.exitCode=2;}
}
