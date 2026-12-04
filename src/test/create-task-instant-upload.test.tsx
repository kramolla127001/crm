// @vitest-environment jsdom
import {afterEach,beforeEach,describe,expect,it,vi} from "vitest";
import {act,cleanup,renderHook,waitFor} from "@testing-library/react";
import {useCreationDraftUploads} from "@/components/tasks/create-task-upload";

const mocks=vi.hoisted(()=>({
 gateway:vi.fn(), upload:vi.fn(),
}));
vi.mock("@/lib/local-client",()=>({
 gateway:mocks.gateway,uploadCreationDraftImage:mocks.upload,
}));
vi.mock("@/lib/toast",()=>({toast:{warning:vi.fn(),error:vi.fn(),success:vi.fn()}}));

const draftId="a1111111-1111-4111-8111-111111111111";
const image=()=>new File(["photo"],"reference.png",{type:"image/png"});
let ids=0;
beforeEach(()=>{
 ids=0;
 const originalCrypto=globalThis.crypto;
 vi.stubGlobal("crypto",{
  randomUUID:()=>"b2222222-2222-4222-8222-"+String(++ids).padStart(12,"0"),
  getRandomValues:(array:Uint8Array)=>originalCrypto.getRandomValues(array),
 });
 // JSDOM has no built-in blob URL API.
 Object.defineProperty(URL,"createObjectURL",{configurable:true,
  value:vi.fn().mockReturnValue("blob:preview")});
 Object.defineProperty(URL,"revokeObjectURL",{configurable:true,
  value:vi.fn()});
 mocks.gateway.mockReset().mockImplementation(async(op:string)=>{
  if(op==="task_draft_begin")return {draft_id:draftId};
  return {ok:true};
 });
 mocks.upload.mockReset().mockResolvedValue(undefined);
});
afterEach(()=>{cleanup();vi.restoreAllMocks();vi.unstubAllGlobals();});

describe("Immediate reference uploads before task creation",()=>{
 it("uploads on selection without creating any task",async()=>{
  let finish:()=>void=()=>{};
  mocks.upload.mockImplementation((_draft:string,_id:string,_file:File,onProgress:(x:number)=>void)=>{
   onProgress(32);
   return new Promise<void>(resolve=>{finish=resolve});
  });
  const {result}=renderHook(()=>useCreationDraftUploads());
  act(()=>result.current.addFiles([image()]));
  await waitFor(()=>expect(mocks.gateway)
   .toHaveBeenCalledWith("task_draft_begin"));
  await waitFor(()=>expect(mocks.upload).toHaveBeenCalledTimes(1));
  expect(mocks.upload.mock.calls[0]?.[0]).toBe(draftId);
  expect(result.current.items[0]?.progress).toBe(32);
  expect(result.current.uploading).toBe(true);
  expect(result.current.canSubmit).toBe(false);
  await act(async()=>{finish();});
  await waitFor(()=>expect(result.current.items[0]?.stage).toBe("done"));
  expect(result.current.canSubmit).toBe(true);
  expect(result.current.getDraftId()).toBe(draftId);
  expect(mocks.gateway.mock.calls.map(x=>x[0])).toEqual(["task_draft_begin"]);
 });

 it("removes the staged server object when the user deletes its thumbnail",async()=>{
  const {result}=renderHook(()=>useCreationDraftUploads());
  act(()=>result.current.addFiles([image()]));
  await waitFor(()=>expect(result.current.canSubmit).toBe(true));
  const itemId=result.current.items[0]!.id;
  await act(async()=>{await result.current.remove(itemId)});
  expect(mocks.gateway).toHaveBeenCalledWith("task_draft_remove",{
   draft_id:draftId,file_id:itemId,
  });
  expect(result.current.items).toHaveLength(0);
  expect(result.current.canSubmit).toBe(false);
  expect(URL.revokeObjectURL).toHaveBeenCalledWith("blob:preview");
 });

 it("cancels staged photos if the user closes the creation form",async()=>{
  const {result}=renderHook(()=>useCreationDraftUploads());
  act(()=>result.current.addFiles([image(),image()]));
  await waitFor(()=>expect(result.current.canSubmit).toBe(true));
  expect(mocks.upload).toHaveBeenCalledTimes(2);
  await act(async()=>{await result.current.discard()});
  expect(mocks.gateway).toHaveBeenCalledWith("task_draft_cancel",{draft_id:draftId});
  expect(result.current.items).toHaveLength(0);
  expect(result.current.getDraftId()).toBeNull();
 });

 it("keeps failed uploads visible and blocks submit until retried",async()=>{
  mocks.upload.mockRejectedValueOnce(new Error("Сбой загрузки"))
   .mockResolvedValue(undefined);
  const {result}=renderHook(()=>useCreationDraftUploads());
  act(()=>result.current.addFiles([image()]));
  await waitFor(()=>expect(result.current.items[0]?.stage).toBe("error"));
  expect(result.current.canSubmit).toBe(false);
  expect(result.current.hasFailures).toBe(true);
  const itemId=result.current.items[0]!.id;
  await act(async()=>{await result.current.retry(itemId)});
  await waitFor(()=>expect(result.current.canSubmit).toBe(true));
  expect(mocks.gateway).toHaveBeenCalledWith("task_draft_remove",{
   draft_id:draftId,file_id:itemId,
  });
  expect(mocks.upload).toHaveBeenCalledTimes(2);
 });

 it("prevents more than fifteen queued images",async()=>{
  const {result}=renderHook(()=>useCreationDraftUploads());
  act(()=>result.current.addFiles(Array.from({length:18},image)));
  expect(result.current.items).toHaveLength(15);
  await waitFor(()=>expect(result.current.canSubmit).toBe(true));
  expect(mocks.upload).toHaveBeenCalledTimes(15);
 });
});
