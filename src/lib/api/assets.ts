import { gateway } from "../local-client";
import type { AssetSlot, AssetVersion } from "../types";
import { AppError } from "./shared";

export async function fetchSlots(taskId: string): Promise<AssetSlot[]> {
  const [slots, versions] = await Promise.all([
    gateway<Omit<AssetSlot, "versions" | "current">[]>("slots", { task_id: taskId }),
    gateway<AssetVersion[]>("versions", { task_id: taskId }),
  ]);
  const bySlot = new Map<string, AssetVersion[]>();
  for (const version of versions) {
    const list = bySlot.get(version.slot_id) ?? [];
    list.push(version);
    bySlot.set(version.slot_id, list);
  }
  return slots.map((s) => {
    const vs = bySlot.get(s.id) ?? [];
    const current = vs.find((v) => v.id === s.current_version_id) ?? null;
    return { ...s, versions: vs, current };
  });
}

export async function assetCommand(taskId: string, command: "create_slot"|"add_version", payload: Record<string, unknown>) {
  return gateway<{ slot_id?: string; version_number?: number }>("asset_command", { task_id: taskId, command, payload });
}

/** Activate a previously uploaded, non-purged version without re-uploading bytes. */
export async function selectAssetVersion(taskId: string, slotId: string, versionId: string) {
  return gateway<{slot_id:string;version_id:string;version_number:number}>(
    "asset_version_select", {task_id:taskId,slot_id:slotId,version_id:versionId});
}

/** Bulk signed Kanban previews: up to 100 already-access-checked tasks per call. */
export async function fetchKanbanCovers(taskIds: readonly string[]): Promise<Record<string,string>> {
  const result: Record<string,string> = {};
  for(let i=0;i<taskIds.length;i+=100) {
    const batch=await gateway<Record<string,string>>("kanban_covers",
      {task_ids:taskIds.slice(i,i+100)});
    Object.assign(result,batch);
  }
  return result;
}

/** Cancel an unregistered upload without affecting already saved image versions. */
export async function cancelAssetUpload(taskId: string, slotId: string, path?: string) {
  return gateway<{ cancelled: boolean; registered?: boolean }>("asset_upload_cancel", {
    task_id: taskId, slot_id: slotId, ...(path ? { path } : {}),
  });
}

/** The backend chooses permanent removal vs. non-destructive archival. */
export async function removeAsset(taskId: string, slotId: string): Promise<{ mode: "hard" | "soft" }> {
  return gateway<{ mode: "hard" | "soft" }>("asset_remove", { task_id: taskId, slot_id: slotId });
}

export async function signedUrl(path: string, download?: string) {
  const data = await gateway<{ signedUrl: string }>("asset_url", { path, ...(download ? { download } : {}) });
  if (!data?.signedUrl) throw new AppError("Не удалось открыть изображение");
  return data.signedUrl;
}
