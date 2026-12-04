// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";
import {optimizeImageForStorage} from "@/lib/image-optimization";

const makeFile=(type:string,name:string,size=400_000)=>
  new File([new Uint8Array(size)],name,{type,lastModified:123456});

afterEach(()=>{vi.restoreAllMocks();vi.unstubAllGlobals();});

describe("Storage upload optimization",()=>{
 it("converts a photographic PNG to a smaller WebP and keeps MIME/name consistent",async()=>{
  const close=vi.fn();
  vi.stubGlobal("createImageBitmap",vi.fn(async()=>({
   width:4000,height:3000,close,
  })));
  const drawImage=vi.fn();
  vi.spyOn(HTMLCanvasElement.prototype,"getContext")
   .mockReturnValue({drawImage,imageSmoothingEnabled:false,imageSmoothingQuality:"low"} as unknown as CanvasRenderingContext2D);
  vi.spyOn(HTMLCanvasElement.prototype,"toBlob")
   .mockImplementation(callback=>callback(new Blob([new Uint8Array(60_000)],{type:"image/webp"})));
  const original=makeFile("image/png","reference.png");
  const result=await optimizeImageForStorage(original,"manager_reference");
  expect(result).not.toBe(original);
  expect(result.name).toBe("reference.webp");
  expect(result.type).toBe("image/webp");
  expect(result.size).toBe(60_000);
  expect(result.lastModified).toBe(original.lastModified);
  expect(drawImage).toHaveBeenCalledWith(expect.anything(),0,0,2048,1536);
  expect(close).toHaveBeenCalledOnce();
 });

 it.each(["design","test_screenshot"] as const)(
  "keeps exact original artwork for %s",async purpose=>{
   const original=makeFile("image/png","screenshot.png");
   const decode=vi.fn();
   vi.stubGlobal("createImageBitmap",decode);
   expect(await optimizeImageForStorage(original,purpose)).toBe(original);
   expect(decode).not.toHaveBeenCalled();
  },
 );

 it("preserves animated GIFs and PNG screenshots in comments",async()=>{
  for(const [purpose,file] of [
   ["manager_reference",makeFile("image/gif","animation.gif")],
   ["comment",makeFile("image/png","screenshot.png")],
  ] as const){
   expect(await optimizeImageForStorage(file,purpose)).toBe(file);
  }
 });

 it("retains the original if the browser cannot encode WebP",async()=>{
  vi.stubGlobal("createImageBitmap",vi.fn(async()=>({
   width:1000,height:1000,close:vi.fn(),
  })));
  vi.spyOn(HTMLCanvasElement.prototype,"getContext")
   .mockReturnValue({drawImage:vi.fn()} as unknown as CanvasRenderingContext2D);
  vi.spyOn(HTMLCanvasElement.prototype,"toBlob")
   .mockImplementation(callback=>callback(new Blob([new Uint8Array(10_000)],{type:"image/png"})));
  const file=makeFile("image/png","original.png");
  expect(await optimizeImageForStorage(file,"stylist_reference")).toBe(file);
 });

 it("does not increase the stored size",async()=>{
  vi.stubGlobal("createImageBitmap",vi.fn(async()=>({
   width:1000,height:1000,close:vi.fn(),
  })));
  vi.spyOn(HTMLCanvasElement.prototype,"getContext")
   .mockReturnValue({drawImage:vi.fn()} as unknown as CanvasRenderingContext2D);
  vi.spyOn(HTMLCanvasElement.prototype,"toBlob")
   .mockImplementation(callback=>callback(new Blob([new Uint8Array(370_000)],{type:"image/webp"})));
  const file=makeFile("image/jpeg","original.jpg");
  expect(await optimizeImageForStorage(file,"ai")).toBe(file);
 });

 it("will not upload a result after cancellation",async()=>{
  const controller=new AbortController();
  controller.abort();
  await expect(optimizeImageForStorage(makeFile("image/png","original.png"),
   "manager_reference",controller.signal)).rejects.toThrow("Загрузка отменена");
 });
});
