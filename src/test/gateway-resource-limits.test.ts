// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";

vi.mock("@/lib/supabase",()=>({
  SUPABASE_URL:"https://example.supabase.co",
  SUPABASE_PUBLISHABLE_KEY:"test-publishable-key",
}));
import {gateway} from "@/lib/local-client";

afterEach(()=>{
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
