import type { AssetSlot, TaskAction, TaskStatus } from "@/lib/types";

export type ReworkSelectionAction = "reject_ai" | "reject_design";

/** Status override into either rework stage must open the reason form. */
export function isReworkDestination(status: TaskStatus): boolean {
 return status==="rework" || status==="design_rework";
}

/** Image selection is restricted to the correct stage and reviewer permission. */
export function availableReworkSelection(
 status: TaskStatus, actions: readonly TaskAction[],
): ReworkSelectionAction | null {
 if(status==="review" && actions.includes("reject_ai"))return "reject_ai";
 if(status==="design_review" && actions.includes("reject_design"))return "reject_design";
 return null;
}

/** Only existing files of the reviewed type can be selected. */
export function selectableReworkSlots(
 slots: readonly AssetSlot[], action: ReworkSelectionAction | null,
): AssetSlot[] {
 if(!action)return [];
 const kind=action==="reject_ai"?"ai":"design";
 return slots.filter(slot=>slot.kind===kind && !!slot.current && !!slot.current_version_id);
}

/** Discard a stale selection if media was deleted or permissions changed. */
export function validReworkSelection(
 selected: readonly string[], candidates: readonly AssetSlot[],
): string[] {
 const allowed=new Set(candidates.map(slot=>slot.id));
 return selected.filter(id=>allowed.has(id));
}
