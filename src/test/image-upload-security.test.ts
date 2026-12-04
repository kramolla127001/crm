import {describe,expect,it} from "vitest";
import {inspectImageBytes,InvalidImageError} from "../../supabase/functions/crm-gateway/image-validation.ts";
import {sanitizeUploadedImage} from "../../supabase/functions/crm-gateway/image-processing.ts";

const bytes=(b64:string)=>Uint8Array.from(atob(b64),ch=>ch.charCodeAt(0));
const png=bytes("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==");
const gif=bytes("R0lGODdhAgACAIEAAP8AAAAAAAAAAAAAACwAAAAAAgACAAAIBgABCAQQEAA7");

describe("Server-side image signature and dimensions",()=>{
 it("accepts real tiny PNG/GIF signatures and dimensions",()=>{
  expect(inspectImageBytes(png,"image/png")).toMatchObject({mime:"image/png",width:2,height:2});
  expect(inspectImageBytes(gif,"image/gif")).toMatchObject({mime:"image/gif",width:2,height:2});
 });
 it("rejects a non-image renamed to PNG and mismatched declared formats",()=>{
  const bogus=new TextEncoder().encode("<script>alert('not an image')</script>");
  expect(()=>inspectImageBytes(bogus,"image/png")).toThrow(InvalidImageError);
  expect(()=>inspectImageBytes(png,"image/jpeg")).toThrow(/не соответствует/);
 });
 it("rejects GIFs without an end marker and PNGs with impossible dimensions",()=>{
  expect(()=>inspectImageBytes(gif.subarray(0,gif.length-1),"image/gif")).toThrow();
  const oversized=Uint8Array.from(png);
  oversized.set([0,1,0,0],16);
  expect(()=>inspectImageBytes(oversized,"image/png")).toThrow(/разрешение/);
 });
 it("rejects non-allowlisted MIME types and files larger than 15 MiB",()=>{
  expect(()=>inspectImageBytes(png,"image/svg+xml")).toThrow(/Неподдерживаемый/);
  expect(()=>inspectImageBytes(new Uint8Array(15*1024*1024+1),"image/png")).toThrow(/Размер/);
 });
});

describe("Sanitizing uploads before Storage",()=>{
 const file=(bytes:Uint8Array,mime:string)=>({type:mime,arrayBuffer:async()=>Uint8Array.from(bytes).buffer}) as File;
 it("accepts and normalizes valid PNG, GIF and WebP",async()=>{
  const webp=bytes("UklGRjwAAABXRUJQVlA4IDAAAADQAQCdASoCAAIAAUAmJaACdLoB+AADsAD+8ut//NgVzXPv9//S4P0uD9Lg/9KQAAA=");
  for(const [buffer,mime] of [[png,"image/png"],[gif,"image/gif"],[webp,"image/webp"]] as const){
   const safe=await sanitizeUploadedImage(file(buffer,mime));
   expect(safe.type).toBe(mime);
   expect(safe.size).toBeGreaterThan(15);
  }
 });
 it("refuses forged MIME and corrupted PNG chunk checksums",async()=>{
  await expect(sanitizeUploadedImage(file(new TextEncoder().encode("fake image bytes"),"image/png"))).rejects.toBeInstanceOf(InvalidImageError);
  const damaged=Uint8Array.from(png);
  damaged[45]=damaged[45]!^1;
  await expect(sanitizeUploadedImage(file(damaged,"image/png"))).rejects.toThrow(/контрольной суммы/);
 });
});
