// @vitest-environment jsdom
import {afterEach,describe,expect,it,vi} from "vitest";

const mocks=vi.hoisted(()=>({
 assetCommand:vi.fn(),uploadLocalImage:vi.fn(),
 optimize:vi.fn(),
}));
vi.mock("@/lib/api",()=>({
 assetCommand:mocks.assetCommand,AppError:class AppError extends Error {},
}));
vi.mock("@/lib/local-client",()=>({uploadLocalImage:mocks.uploadLocalImage}));
vi.mock("@/lib/image-optimization",()=>({optimizeImageForStorage:mocks.optimize}));
import {uploadAsset} from "@/lib/upload";

afterEach(()=>{
 mocks.assetCommand.mockReset();
 mocks.uploadLocalImage.mockReset();
 mocks.optimize.mockReset();
});

describe("CRM Storage metadata after optimization",()=>{
 it("uploads WebP bytes with matching path, filename and MIME",async()=>{
  const original=new File([new Uint8Array(500_000)],"photo.png",{type:"image/png"});
  const smaller=new File([new Uint8Array(40_000)],"photo.webp",{type:"image/webp"});
  mocks.optimize.mockResolvedValue(smaller);
  mocks.uploadLocalImage.mockResolvedValue(undefined);
  mocks.assetCommand.mockResolvedValue({});
  const slotId="22222222-2222-4222-8222-222222222222";
  const taskId="11111111-1111-4111-8111-111111111111";
  await uploadAsset({taskId,kind:"manager_reference",file:original,slotId});
  expect(mocks.optimize).toHaveBeenCalledWith(original,"manager_reference",undefined);
  expect(mocks.uploadLocalImage).toHaveBeenCalledOnce();
  const storagePath=mocks.uploadLocalImage.mock.calls[0]![0] as string;
  expect(storagePath).toContain(`${taskId}/${slotId}/`);
  expect(storagePath).toMatch(/-photo\.webp$/);
  expect(mocks.uploadLocalImage.mock.calls[0]![1]).toBe(smaller);
  expect(mocks.assetCommand).toHaveBeenCalledWith(taskId,"add_version",{
   slot_id:slotId,storage_path:storagePath,
   filename:"photo.webp",mime_type:"image/webp",
  });
 });
});
