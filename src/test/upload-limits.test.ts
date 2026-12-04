// @vitest-environment jsdom
import {describe,expect,it} from "vitest";
import {MAX_PHOTOS_PER_KIND,MAX_GALLERY_PHOTOS_PER_KIND,MAX_CREATION_PHOTOS,MAX_PHOTO_BYTES,selectPhotoUploadBatch,isUploadInFlight,shouldShowUploadPreview} from "@/lib/upload-limits";

const photo=(i:number,type="image/png",bytes=1)=>new File([new Uint8Array(bytes)],`image-${i}.png`,{type});

describe("Photo attachment limits",()=>{
 it("accepts at most 15 photographs of a kind",()=>{
  const files=Array.from({length:19},(_,i)=>photo(i));
  expect(selectPhotoUploadBatch(files,0)).toEqual({
   accepted:files.slice(0,MAX_PHOTOS_PER_KIND),invalidCount:0,excessCount:4,
  });
 });
 it("permits 20 manager reference photos while creating a new task",()=>{
  const photos=Array.from({length:23},(_,i)=>photo(i));
  const batch=selectPhotoUploadBatch(photos,0,0,MAX_CREATION_PHOTOS);
  expect(batch.accepted).toEqual(photos.slice(0,20));
  expect(batch.excessCount).toBe(3);
 });
 it("counts already-added manager references while creating a task",()=>{
  const batch=selectPhotoUploadBatch([photo(1),photo(2)],19,0,MAX_CREATION_PHOTOS);
  expect(batch.accepted).toHaveLength(1);
  expect(batch.excessCount).toBe(1);
  expect(selectPhotoUploadBatch([photo(3)],20,0,MAX_CREATION_PHOTOS).accepted).toHaveLength(0);
 });
 it("accepts exactly 20 pictures in task galleries and rejects the 21st",()=>{
  const files=Array.from({length:23},(_,i)=>photo(i));
  const result=selectPhotoUploadBatch(files,0,0,MAX_GALLERY_PHOTOS_PER_KIND);
  expect(result.accepted).toHaveLength(20);
  expect(result.accepted).toEqual(files.slice(0,20));
  expect(result.excessCount).toBe(3);
 });
 it("counts gallery photos already saved and uploading",()=>{
  const batch=selectPhotoUploadBatch([photo(1),photo(2),photo(3)],18,1,MAX_GALLERY_PHOTOS_PER_KIND);
  expect(batch.accepted).toHaveLength(1);
  expect(batch.excessCount).toBe(2);
 });
 it("counts already-saved and in-flight uploads",()=>{
  const batch=selectPhotoUploadBatch([photo(1),photo(2),photo(3)],12,2);
  expect(batch.accepted).toHaveLength(1);
  expect(batch.excessCount).toBe(2);
 });
 it("rejects invalid types, empty files and larger-than-15-MiB images",()=>{
  const good=photo(1,"image/jpeg");
  const tooBig=photo(2,"image/png",MAX_PHOTO_BYTES+1);
  const bad=photo(3,"application/pdf");
  const empty=new File([],"empty.png",{type:"image/png"});
  const result=selectPhotoUploadBatch([good,tooBig,bad,empty],0);
  expect(result.accepted).toEqual([good]);
  expect(result.invalidCount).toBe(3);
  expect(result.excessCount).toBe(0);
 });
 it("does not reject allowed exact-size images",()=>{
  const exact=photo(1,"image/webp",MAX_PHOTO_BYTES);
  expect(selectPhotoUploadBatch([exact],14).accepted).toEqual([exact]);
 });
});

describe("Ghost upload placeholders",()=>{
 it("shows only in-flight attempts and never completed or failed entries",()=>{
  expect(["queued","slot","upload","register"].every(isUploadInFlight)).toBe(true);
  expect(isUploadInFlight("done")).toBe(false);
  expect(isUploadInFlight("error")).toBe(false);
 });
});

describe("Seamless photo-card handoff",()=>{
 it("retains a local preview after successful registration until the saved photo appears",()=>{
  expect(shouldShowUploadPreview("queued",false)).toBe(true);
  expect(shouldShowUploadPreview("upload",false)).toBe(true);
  expect(shouldShowUploadPreview("register",false)).toBe(true);
  expect(shouldShowUploadPreview("done",false)).toBe(true);
  expect(shouldShowUploadPreview("done",true)).toBe(false);
 });
 it("never resurrects a cancelled or failed photo",()=>{
  expect(shouldShowUploadPreview("error",false)).toBe(false);
  expect(shouldShowUploadPreview("error",true)).toBe(false);
 });
});
