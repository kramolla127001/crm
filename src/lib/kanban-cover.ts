import { activeMaterialKind } from "@/lib/material-gallery";
import type { AssetKind, AssetSlot, AssetVersion, TaskStatus } from "@/lib/types";

/**
 * Choose a permitted, currently visible image to represent a task in Kanban.
 * The caller must use the existing authorized `fetchSlots` response; this
 * function never guesses paths or bypasses the CRM file access rules.
 */
export function chooseKanbanCover(slots: readonly AssetSlot[], status: TaskStatus): AssetVersion | null {
  const currentKind = activeMaterialKind(status);
  const fallback: readonly AssetKind[] = [
    "design", "test_screenshot", "ai", "stylist_reference", "manager_reference",
  ];
  const eligible = slots.filter(slot => {
    const file = slot.current;
    if (!file || !file.storage_path) return false;
    // Only actual images can be used in an <img>; other assets get the fallback.
    return !file.mime_type || file.mime_type.startsWith("image/");
  });
  eligible.sort((a, b) => {
    const priority = (kind: AssetKind) =>
      kind === currentKind ? -1 : fallback.indexOf(kind);
    return priority(a.kind) - priority(b.kind) || a.slot_number - b.slot_number;
  });
  return eligible[0]?.current ?? null;
}
