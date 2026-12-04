import { describe, expect, it } from "vitest";
import { chooseKanbanCover } from "@/lib/kanban-cover";
import type { AssetKind, AssetSlot } from "@/lib/types";

function slot(kind: AssetKind, slot_number: number, path: string, mime_type = "image/png"): AssetSlot {
  return {
    id: path, task_id: "task", kind, slot_number,
    review_state: "pending", current_version_id: path, created_at: "",
    current: {
      id: path, slot_id: path, version_number: 1,
      storage_path: path, filename: "photo.png", mime_type,
      created_at: "", created_by: null,
    },
    versions: [],
  };
}

describe("Kanban cover selection", () => {
  it("prefers current-stage photos", () => {
    const photos = [
      slot("manager_reference", 1, "manager.png"),
      slot("stylist_reference", 1, "stylist.png"),
      slot("ai", 1, "ai.png"),
      slot("design", 1, "design.png"),
    ];
    expect(chooseKanbanCover(photos, "to_do")?.storage_path).toBe("manager.png");
    expect(chooseKanbanCover(photos, "stylist")?.storage_path).toBe("stylist.png");
    expect(chooseKanbanCover(photos, "review")?.storage_path).toBe("ai.png");
    expect(chooseKanbanCover(photos, "design_review")?.storage_path).toBe("design.png");
  });

  it("uses already completed-stage photos when the current stage has none", () => {
    const photos = [slot("manager_reference", 1, "manager.png"), slot("ai", 1, "ai.png")];
    expect(chooseKanbanCover(photos, "design")?.storage_path).toBe("ai.png");
  });

  it("selects the first photo within its section rather than switching unpredictably", () => {
    const photos = [slot("ai", 2, "second.png"), slot("ai", 1, "first.png")];
    expect(chooseKanbanCover(photos, "in_progress")?.storage_path).toBe("first.png");
  });

  it("skips non-images and empty slots", () => {
    const pdf = slot("ai", 1, "document.pdf", "application/pdf");
    const blank = { ...slot("design", 1, "blank.png"), current: null, current_version_id: null };
    expect(chooseKanbanCover([pdf, blank], "design")).toBeNull();
    expect(chooseKanbanCover([], "to_do")).toBeNull();
  });
});
