import { assetCommand, AppError } from "./api";
import { uploadLocalImage } from "./local-client";
import { optimizeImageForStorage } from "./image-optimization";
import type { AssetKind } from "./types";

/** ASCII-safe private storage paths; original filenames remain in asset_versions. */
export function safeStorageName(name: string) {
  const dot = name.lastIndexOf(".");
  const base = dot > 0 ? name.slice(0, dot) : name;
  const ext = dot > 0 ? name.slice(dot + 1) : "";
  const clean = base.normalize("NFKD").replace(/[^a-zA-Z0-9._-]+/g, "_")
    .replace(/_+/g, "_").replace(/^_|_$/g, "").slice(0, 80);
  const cleanExt = ext.replace(/[^a-zA-Z0-9]/g, "").slice(0, 10);
  return `${clean || "file"}${cleanExt ? `.${cleanExt}` : ""}`;
}
export type UploadStage = "slot" | "upload" | "register" | "done";
/** Every request uses the independent CRM session, not Supabase Auth. */
export async function uploadAsset(opts: {
  taskId: string; kind: AssetKind; file: File; slotId?: string;
  onProgress?: (percent: number, stage: UploadStage) => void;
  /** Expose a new slot before transferring or registering its photo. */
  onSlotCreated?: (slotId: string) => void;
  onStoragePath?: (path: string) => void;
  signal?: AbortSignal;
}) {
  const { taskId, kind, file, onProgress, signal } = opts;
  const ensureActive = () => { if (signal?.aborted) throw new Error("Загрузка отменена"); };
  ensureActive();
  if (file.size > 15 * 1024 * 1024) throw new AppError("Максимальный размер файла 15 МБ");
  if (!["image/jpeg","image/png","image/webp","image/gif"].includes(file.type)) throw new AppError("Неподдерживаемый формат изображения");
  const storedFile = await optimizeImageForStorage(file, kind, signal);
  ensureActive();
  let slotId = opts.slotId;
  if (!slotId) {
    onProgress?.(0,"slot");
    const res = await assetCommand(taskId,"create_slot",{ kind });
    if (!res.slot_id) throw new AppError("Сервер не вернул идентификатор слота");
    slotId = res.slot_id;
    opts.onSlotCreated?.(slotId);
  }
  ensureActive();
  const path = `${taskId}/${slotId}/${crypto.randomUUID()}-${safeStorageName(storedFile.name)}`;
  opts.onStoragePath?.(path);
  ensureActive();
  await uploadLocalImage(path,storedFile,(p)=>onProgress?.(p,"upload"),signal);
  ensureActive();
  onProgress?.(100,"register");
  await assetCommand(taskId,"add_version",{
    slot_id:slotId,storage_path:path,filename:storedFile.name,mime_type:storedFile.type,
  });
  onProgress?.(100,"done");
  return slotId;
}
