import {describe,expect,it} from "vitest";
import {assetStorageLocation} from "../../supabase/functions/crm-gateway/asset-storage-location";

describe("private asset source routing",()=>{
 it("uses a source library object instead of a duplicate task-assets file",()=>{
  expect(assetStorageLocation("task/slot/random.jpg","Каталог/оригинал.jpg")).toEqual({
   bucket:"stylist-library",path:"Каталог/оригинал.jpg",
  });
 });
 it("keeps normal computer uploads in task-assets",()=>{
  expect(assetStorageLocation("task/slot/upload.png",null)).toEqual({
   bucket:"task-assets",path:"task/slot/upload.png",
  });
 });
 it("never treats a missing source key as an external Storage reference",()=>{
  expect(assetStorageLocation("task/slot/old-copy.png","")).toEqual({
   bucket:"task-assets",path:"task/slot/old-copy.png",
  });
 });
});
