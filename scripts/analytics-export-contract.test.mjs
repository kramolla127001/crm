// Run from the repository with Node 22.16+; no npm dependencies, network,
// browser credentials or live database. Only the environment and RPC transport
// are replaced; the real frontend API, Gateway, export guard and serializer run.
import {test} from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {registerHooks} from "node:module";
const lib=new URL("../src/lib/",import.meta.url).href;
registerHooks({resolve(specifier,context,nextResolve){
 if(context.parentURL?.startsWith(lib)&&specifier==="./supabase")
  return {url:"data:text/javascript,export const SUPABASE_URL='https://crm-test.invalid',SUPABASE_PUBLISHABLE_KEY='test';",shortCircuit:true};
 if(context.parentURL?.startsWith(lib)&&specifier.startsWith(".")&&!/\.[a-z]+$/i.test(specifier))
  return nextResolve(specifier+".ts",context);
 return nextResolve(specifier,context);
}});
const {gateway,LocalApiError}=await import("../src/lib/local-client.ts");
const {runReport}=await import("../src/lib/api/analytics-reports.ts");
const {runLibraryItem}=await import("../src/lib/api/analytics-library.ts");
const {exportFreshReport}=await import("../src/lib/analytics-export-session.ts");
const {reportExportRows,exportHeaders,exportCsv,exportXlsx}=await import("../src/lib/analytics-export.ts");
const {handleAnalyticsRoute}=await import("../supabase/functions/crm-gateway/analytics-routes.ts");
const capture=JSON.parse(readFileSync(new URL("../docs/e6/export-rpc-contract.json",import.meta.url),"utf8"));
const tokens={old:"a".repeat(64),new:"b".repeat(64)};
let storage,downloads,blobs,calls,transport;
function setSession(id,token=tokens[id]){
 storage.set("crm-local-session",JSON.stringify({id,token,login:id,expiresAt:Date.now()+60_000}));
}
function reset(){
 storage=new Map();downloads=[];blobs=new Map();calls=[];
 globalThis.window={sessionStorage:{getItem:k=>storage.get(k)??null,setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)},dispatchEvent(){},setTimeout:f=>{f();return 0;}};
 globalThis.document={body:{appendChild(){}},createElement(tag){
  assert.equal(tag,"a");return {href:"",download:"",click(){downloads.push({name:this.download,blob:blobs.get(this.href)});},remove(){}};
 }};
 URL.createObjectURL=blob=>{const url="blob:fixture/"+blobs.size;blobs.set(url,blob);return url;};
 URL.revokeObjectURL=url=>{blobs.delete(url);};
 setSession("old");
 globalThis.fetch=async(url,init)=>{
  assert.equal(url,"https://crm-test.invalid/functions/v1/crm-gateway");assert.equal(init.cache,"no-store");
  const {op,data}=JSON.parse(init.body),token=init.headers["x-crm-session"];calls.push({op,data,token});
  return transport(op,data,token);
 };
}
const original={fetch:globalThis.fetch,createObjectURL:URL.createObjectURL,revokeObjectURL:URL.revokeObjectURL};
function cleanup(){globalThis.fetch=original.fetch;URL.createObjectURL=original.createObjectURL;URL.revokeObjectURL=original.revokeObjectURL;delete globalThis.window;delete globalThis.document;}
const cell=(row,key)=>row[exportHeaders.indexOf(key)];
function checkRows(source,expectedCount){
 const rows=reportExportRows(source);
 assert.equal(rows.length-1,expectedCount);
 assert.deepEqual(new Set(rows.slice(1).map(row=>cell(row,"metric"))),new Set(source.config.metrics));
 for(const row of rows.slice(1)){
  assert.equal(cell(row,"from_inclusive"),source.result.from);
  assert.equal(cell(row,"until_exclusive"),source.result.until);
  assert.equal(cell(row,"calculated_at"),source.result.as_of);
 }
 return rows;
}
function rpcReply(source,kind="report"){
 return (op,data,token)=>handleAnalyticsRoute(op,data,token,async(name,args)=>{
  assert.equal(args.p_token,tokens.old);
  assert.equal(name,kind==="report"?"local_crm_report_run":"local_crm_analytics_library_run");
  if(kind==="report")assert.deepEqual(args.p_config,source.config);
  else{
   assert.equal(args.p_tile,"tile1");assert.equal(args.p_revision,"9007199254740993");
   assert.deepEqual(args.p_filters,{period:"fixed",from:"2026-01-05",until:"2026-01-07"});
  }
  return {data:kind==="report"?source.result:{config:source.config,result:source.result},error:null};
 });
}
const loadReport=config=>async()=>({config,result:await runReport(config)});
const item={id:"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",kind:"dashboard",revision:"9007199254740993",name:"Fixture",definition:{version:1,tiles:[{id:"tile1",title:"Fixture",width:"half",config:capture.flow.config}]},shared:true,archived:false,owned:false,audience:null};
test("actual SQL cohort and flow projections: every selected metric exports through real client and handler",async()=>{
 reset();
 try{
  for(const [source,count] of [[capture.cohort,14],[capture.flow,30]]){
   transport=rpcReply(source);
   const rows=checkRows(source,count);
   await exportFreshReport("old",loadReport(source.config),"csv",()=>true);
   await exportFreshReport("old",loadReport(source.config),"xlsx",()=>true);
   const csv=downloads.at(-2),xlsx=downloads.at(-1);
   assert.equal(csv.name,"crm-report-"+source.result.from+"-"+source.result.until+".csv");
   assert.deepEqual(new Uint8Array(await csv.blob.arrayBuffer()),exportCsv(rows));
   assert.deepEqual(new Uint8Array(await xlsx.blob.arrayBuffer()),exportXlsx(rows));
   assert.ok(xlsx.name.endsWith(".xlsx"));
  }
  assert.equal(calls.length,4);
  const rows=reportExportRows(capture.flow);
  assert.equal(cell(rows.find(r=>cell(r,"measure")==="lead_mean_seconds"),"value"),"28800.000");
  const unassigned=reportExportRows(capture.cohort).filter(r=>cell(r,"group_unassigned")==="true");
  assert.equal(unassigned.length,6);
 }finally{cleanup();}
});
test("shared tile export uses server-effective filters and selected result, not stored template dates",async()=>{
 reset();
 try{
  transport=rpcReply(capture.dashboard,"dashboard");
  const filters={period:"fixed",from:"2026-01-05",until:"2026-01-07"};
  await exportFreshReport("old",()=>runLibraryItem(item,"tile1",filters),"xlsx",()=>true);
  assert.equal(calls.length,1);
  assert.deepEqual(calls[0].data,{id:item.id,revision:item.revision,tile:"tile1",filters});
  assert.equal(downloads[0].name,"crm-report-2026-01-05-2026-01-07.xlsx");
  const rows=checkRows(capture.dashboard,7);
  assert.deepEqual(new Uint8Array(await downloads[0].blob.arrayBuffer()),exportXlsx(rows));
 }finally{cleanup();}
});
test("401,403,409,422,503 responses cannot trigger file creation",async()=>{
 reset();
 try{
  for(const [code,status] of [["28000",401],["42501",403],["40001",409],["22023",422],["PGRST202",503]]){
   setSession("old");
   transport=(op,data,token)=>handleAnalyticsRoute(op,data,token,async()=>({data:null,error:{code,message:"SYNTHETIC_DENIAL"}}));
   await assert.rejects(exportFreshReport("old",loadReport(capture.cohort.config),"xlsx",()=>true),e=>e instanceof LocalApiError&&e.status===status);
  }
  assert.equal(downloads.length,0);
 }finally{cleanup();}
});
test("session change during queue and pending response: old reads are rejected, new session is not cleared",async()=>{
 reset();
 try{
  const pending=[];
  transport=()=>new Promise(resolve=>pending.push(resolve));
  const reads=Array.from({length:7},()=>gateway("crm_report_run",{config:capture.cohort.config}));
  const settled=Promise.allSettled(reads);assert.equal(calls.length,6);
  setSession("new");
  for(const resolve of pending)resolve(new Response(JSON.stringify({data:{private:"old"}})));
  const results=await settled;assert.equal(results.length,7);
  for(const r of results){assert.equal(r.status,"rejected");assert.equal(r.reason.code,"CRM_SESSION_CHANGED");}
  assert.equal(calls.length,6);
  assert.equal(JSON.parse(storage.get("crm-local-session")).id,"new");
 }finally{cleanup();}
});
test("export guard blocks wrong owner, unmounted panel, and same-user token rotation",async()=>{
 reset();
 try{
  const source=capture.cohort;
  let loads=0;const load=async()=>{loads++;return source;};
  await assert.rejects(exportFreshReport("new",load,"csv",()=>true),{code:"CRM_SESSION_CHANGED"});assert.equal(loads,0);
  await exportFreshReport("old",load,"csv",()=>false);assert.equal(loads,1);
  let resolve;const pending=exportFreshReport("old",()=>new Promise(r=>{resolve=r;}),"xlsx",()=>true);
  setSession("old","c".repeat(64));resolve(source);
  await assert.rejects(pending,{code:"CRM_SESSION_CHANGED"});
  assert.equal(downloads.length,0);
 }finally{cleanup();}
});
test("old 401 response cannot log out a newly authenticated account",async()=>{
 reset();
 try{
  let resolve;transport=()=>new Promise(r=>{resolve=r;});
  const pending=gateway("crm_report_run",{config:capture.cohort.config});
  setSession("new");resolve(new Response(JSON.stringify({error:"Expired"}),{status:401}));
  await assert.rejects(pending,{code:"CRM_SESSION_CHANGED"});
  assert.equal(JSON.parse(storage.get("crm-local-session")).id,"new");
 }finally{cleanup();}
});
