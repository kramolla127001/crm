// No network, credentials or live database. Real HTTP response and RPC mapping.
import {handleAnalyticsRoute,type AnalyticsRpc} from "../../supabase/functions/crm-gateway/analytics-routes.ts";
const token="a".repeat(64),id="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",rev="9007199254740993";
const config={version:1,mode:"flow",from:"2026-01-01",until:"2026-02-01",process_id:id,metrics:["transitions"]};
const audience={mode:"personal",roles:[],teams:[],departments:[]};
const filters={period:"last_7_days"};
const dateArgs={from:config.from,until:config.until,timezone:"UTC",metric:"transitions",bucket:{},after:rev};
type Case={op:string;data:Record<string,unknown>;name:string;params:Record<string,unknown>};
const cases:Case[]=[
 {op:"crm_reports_list",data:{},name:"local_crm_reports_list",params:{}},
 {op:"crm_report_save",data:{report_id:id,revision:rev,name:"A",config},name:"local_crm_report_save",params:{p_report:id,p_revision:rev,p_name:"A",p_config:config}},
 {op:"crm_report_archive_set",data:{report_id:id,revision:rev,archived:true},name:"local_crm_report_archive_set",params:{p_report:id,p_revision:rev,p_archived:true}},
 {op:"crm_report_processes",data:{after:id},name:"local_crm_report_processes",params:{p_after:id}},
 {op:"crm_report_run",data:{config},name:"local_crm_report_run",params:{p_config:config}},
 {op:"crm_report_drilldown",data:{config,...dateArgs},name:"local_crm_report_drilldown",params:{p_config:config,p_zone:"UTC",p_metric:"transitions",p_bucket:{},p_after:rev}},
 {op:"crm_analytics_library_list",data:{after:null},name:"local_crm_analytics_library_list",params:{p_after:null}},
 {op:"crm_analytics_audience_options",data:{kind:"report"},name:"local_crm_analytics_audience_options",params:{p_kind:"report"}},
 {op:"crm_analytics_library_save",data:{id:null,revision:null,kind:"report",name:"B",definition:config,audience},name:"local_crm_analytics_library_save",params:{p_id:null,p_revision:null,p_kind:"report",p_name:"B",p_definition:config,p_audience:audience}},
 {op:"crm_analytics_library_archive",data:{id,revision:rev,archived:false},name:"local_crm_analytics_library_archive",params:{p_id:id,p_revision:rev,p_archived:false}},
 {op:"crm_analytics_library_run",data:{id,revision:rev,tile:"tile1",filters},name:"local_crm_analytics_library_run",params:{p_id:id,p_revision:rev,p_tile:"tile1",p_filters:filters}},
 {op:"crm_analytics_library_drilldown",data:{id,revision:rev,tile:"tile1",filters,...dateArgs},name:"local_crm_analytics_library_drilldown",params:{p_id:id,p_revision:rev,p_tile:"tile1",p_filters:filters,p_from:config.from,p_until:config.until,p_zone:"UTC",p_metric:"transitions",p_bucket:{},p_after:rev}},
 {op:"crm_analytics_catalog",data:{},name:"local_crm_analytics_catalog",params:{}},
 {op:"crm_analytics_overview",data:{from:config.from,until:config.until,process_id:id},name:"local_crm_analytics_overview",params:{p_from:config.from,p_until:config.until,p_process:id}},
 {op:"crm_analytics_flow",data:{from:config.from,until:config.until,process_id:null},name:"local_crm_analytics_flow",params:{p_from:config.from,p_until:config.until,p_process:null}}
];
function eq(a:unknown,b:unknown){
 const stable=(v:unknown):unknown=>Array.isArray(v)?v.map(stable):v!==null&&typeof v==="object"?Object.fromEntries(Object.entries(v).sort(([a],[b])=>a.localeCompare(b)).map(([k,x])=>[k,stable(x)])):v;
 if(JSON.stringify(stable(a))!==JSON.stringify(stable(b)))throw Error("Contract assertion: "+JSON.stringify({actual:a,expected:b}));
}
const result={count:rev,items:[{event_id:rev}]};
function fixture(error:{code?:string;message?:string;details?:string}|null=null){
 const calls:{name:string;params:Record<string,unknown>}[]=[];
 const rpc:AnalyticsRpc=async(name,params)=>{calls.push({name,params});return {data:result,error};};
 return {calls,rpc};
}
async function request(op:string,data:unknown,rpc:AnalyticsRpc,session=token){
 const response=await handleAnalyticsRoute(op,data,session,rpc);
 if(!response)throw Error("Recognized operation fell through");
 eq(response.headers.get("cache-control"),"no-store");
 return {status:response.status,body:await response.json()};
}
for(const c of cases)Deno.test("fixed analytics mapping: "+c.op,async()=>{
 const {rpc,calls}=fixture();
 eq(await request(c.op,{...c.data,p_token:"wrong",actor_id:id,role:"superuser",rpc:"evil"},rpc),{status:200,body:{data:result}});
 eq(calls,[{name:c.name,params:{p_token:token,...c.params}}]);
});
Deno.test("all recognized routes reject invalid session before RPC",async()=>{
 const {rpc,calls}=fixture();
 for(const c of cases)eq((await request(c.op,c.data,rpc,"bad")).status,401);
 eq(calls,[]);
});
Deno.test("invalid input rejected without RPC",async()=>{
 const {rpc,calls}=fixture();
 const bad:[string,unknown][]=[
 ["crm_report_run",null],["crm_report_run",[]],["crm_report_run",{config:[]}],
 ["crm_report_run",{config:{x:"x".repeat(8193)}}],
 ["crm_report_save",{name:"x",config,report_id:id,revision:1}],
 ["crm_report_save",{name:"x",config,report_id:null,revision:rev}],
 ["crm_report_archive_set",{report_id:id,revision:"9223372036854775808",archived:true}],
 ["crm_report_processes",{after:"invalid"}],
 ["crm_report_drilldown",{config,...dateArgs,after:"01"}],
 ["crm_report_drilldown",{config,...dateArgs,after:"9223372036854775808"}],
 ["crm_report_drilldown",{config,...dateArgs,bucket:[]}],
 ["crm_report_drilldown",{config,...dateArgs,bucket:{x:"x".repeat(1025)}}],
 ["crm_analytics_library_list",{after:1}],
 ["crm_analytics_audience_options",{kind:"unknown"}],
 ["crm_analytics_library_save",{id:null,revision:null,kind:"report",name:"A",definition:config,audience:[]}],
 ["crm_analytics_library_run",{id,revision:rev,tile:"../tile"}],
 ["crm_analytics_library_run",{id,revision:rev,tile:null,filters:null}],
 ["crm_analytics_library_drilldown",{id,revision:rev,tile:"tile1",...dateArgs,from:"bad"}],
 ["crm_analytics_library_drilldown",{id,revision:rev,tile:"tile1",...dateArgs,after:1}],
 ["crm_analytics_overview",{from:"bad",until:config.until,process_id:null}],
 ["crm_analytics_flow",{from:config.from,until:config.until,process_id:"bad"}]
 ];
 for(const [op,data] of bad)eq((await request(op,data,rpc)).status,400);
 eq(calls,[]);
});
Deno.test("optional dashboard filters and exact cursor forms",async()=>{
 const {rpc,calls}=fixture();
 await request("crm_analytics_library_run",{id,revision:rev,tile:null},rpc);
 await request("crm_analytics_library_drilldown",{id,revision:rev,tile:null,...dateArgs,after:id},rpc);
 eq(calls[0]?.params,{p_token:token,p_id:id,p_revision:rev,p_tile:null});
 eq(calls[1]?.params,{p_token:token,p_id:id,p_revision:rev,p_tile:null,p_filters:null,p_from:config.from,p_until:config.until,p_zone:"UTC",p_metric:"transitions",p_bucket:{},p_after:id});
});
Deno.test("SQL errors mapped without raw diagnostics or successful data",async()=>{
 for(const c of [cases[4]!,cases[11]!]){
  for(const [code,status] of [["28000",401],["42501",403],["PGRST202",503],["42883",503],["55000",503],["40001",409],["23505",409],["22023",422],["22008",422],["22007",422]] as const){
   const {rpc,calls}=fixture({code,message:"SYNTHETIC_PRIVATE_DB_ERROR",details:"SYNTHETIC_PRIVATE_DETAILS"});
   const r=await request(c.op,c.data,rpc);
   eq(r.status,status);eq(calls.length,1);
   if(JSON.stringify(r.body).includes("SYNTHETIC_PRIVATE")||Object.hasOwn(r.body,"data"))throw Error("Database error or successful data leaked");
  }
 }
});
Deno.test("unrelated operation falls through without RPC",async()=>{
 const {rpc,calls}=fixture();
 eq(await handleAnalyticsRoute("local_crm_report_run",{},token,rpc),null);
 eq(await handleAnalyticsRoute("crm_report_unknown",{},token,rpc),null);
 eq(await handleAnalyticsRoute("me",{},token,rpc),null);
 eq(calls,[]);
});
