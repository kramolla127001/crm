// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";

vi.mock("@/lib/supabase",()=>({
  SUPABASE_URL:"https://example.supabase.co",
  SUPABASE_PUBLISHABLE_KEY:"test-publishable-key",
}));
import {gateway} from "@/lib/local-client";
import {exportFreshReport} from "@/lib/analytics-export-session";
import type {ExportSource} from "@/lib/analytics-export";

afterEach(()=>{
  window.sessionStorage.clear();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("CRM gateway backpressure",()=>{
  it("permits only six concurrent reads and drains waiting queries",async()=>{
    const pending:Array<(response:Response)=>void>=[];
    const fetchMock=vi.fn(()=>new Promise<Response>(resolve=>pending.push(resolve)));
    vi.stubGlobal("fetch",fetchMock);
    const queries=Array.from({length:10},()=>gateway("task",{task_id:"sample"}));
    expect(fetchMock).toHaveBeenCalledTimes(6);
    for(let i=0;i<6;i++) pending[i]!(
      new Response(JSON.stringify({data:{ok:true}}),{status:200}));
    await vi.waitFor(()=>expect(fetchMock).toHaveBeenCalledTimes(10));
    for(let i=6;i<10;i++) pending[i]!(
      new Response(JSON.stringify({data:{ok:true}}),{status:200}));
    await expect(Promise.all(queries)).resolves.toHaveLength(10);
  });

  it("does not queue status mutations behind pending reads",async()=>{
    const pending:Array<(response:Response)=>void>=[];
    const fetchMock=vi.fn(()=>new Promise<Response>(resolve=>pending.push(resolve)));
    vi.stubGlobal("fetch",fetchMock);
    const reads=Array.from({length:6},()=>gateway("task",{task_id:"sample"}));
    const mutation=gateway("task_command",{type:"action",action:"route_styling"});
    expect(fetchMock).toHaveBeenCalledTimes(7);
    for(const resolve of pending)resolve(
      new Response(JSON.stringify({data:{ok:true}}),{status:200}));
    await Promise.all([...reads,mutation]);
  });

  it("returns an actionable timeout instead of waiting for Edge 546",async()=>{
    vi.useFakeTimers();
    const fetchMock=vi.fn((_:unknown,init?:RequestInit)=>new Promise<Response>((_resolve,reject)=>{
      init?.signal?.addEventListener("abort",()=>reject(
        new DOMException("The operation was aborted","AbortError")),{once:true});
    }));
    vi.stubGlobal("fetch",fetchMock);
    const mutation=gateway("task_command",{type:"action",action:"route_styling"});
    const assertion=expect(mutation).rejects.toMatchObject({
      status:504,code:"CRM_REQUEST_TIMEOUT",
    });
    await vi.advanceTimersByTimeAsync(20_000);
    await assertion;
  });
});

// All identities and tokens below are synthetic and never sent to a live host.
const session=(id:string,token:string)=>window.sessionStorage.setItem("crm-local-session",JSON.stringify({id,token:token.repeat(64),login:id,expiresAt:Date.now()+60_000}));
it("does not execute queued reads or deliver in-flight responses for a changed session",async()=>{
  session("old","a");
  const pending:Array<(response:Response)=>void>=[];
  const fetchMock=vi.fn(()=>new Promise<Response>(resolve=>pending.push(resolve)));
  vi.stubGlobal("fetch",fetchMock);
  const requests=Array.from({length:7},()=>gateway("crm_report_run",{}));
  const settled=Promise.allSettled(requests);
  expect(fetchMock).toHaveBeenCalledTimes(6);
  session("new","b");
  for(const resolve of pending)resolve(new Response(JSON.stringify({data:{private:"old"}}),{status:200}));
  for(const result of await settled){
    expect(result.status).toBe("rejected");
    if(result.status==="rejected")expect(result.reason).toMatchObject({code:"CRM_SESSION_CHANGED"});
  }
  expect(fetchMock).toHaveBeenCalledTimes(6);
});
it("does not download an export after a session change or an access failure",async()=>{
  session("old","a");
  const click=vi.spyOn(HTMLAnchorElement.prototype,"click").mockImplementation(()=>{});
  try{
    let resolve!: (source:ExportSource)=>void;
    const source:ExportSource={config:{version:1,mode:"cohort",from:"2026-01-05",until:"2026-01-06",process_id:null,metrics:["created"]},result:{from:"2026-01-05",until:"2026-01-06",timezone:"UTC",as_of:"2026-12-09T00:00:00Z",excluded_incomplete_requests:"0",metrics:{created:"1"}}};
    const pending=exportFreshReport("old",()=>new Promise(r=>{resolve=r;}),"csv",()=>true);
    const assertion=expect(pending).rejects.toMatchObject({code:"CRM_SESSION_CHANGED"});
    session("new","b");resolve(source);await assertion;
    await expect(exportFreshReport("new",async()=>{throw new Error("Denied");},"xlsx",()=>true)).rejects.toThrow("Denied");
    await expect(exportFreshReport("old",async()=>source,"csv",()=>true)).rejects.toMatchObject({code:"CRM_SESSION_CHANGED"});
    await exportFreshReport("new",async()=>source,"csv",()=>false);
    expect(click).not.toHaveBeenCalled();
  }finally{click.mockRestore();}
});
