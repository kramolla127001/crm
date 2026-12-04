import { describe, expect, it } from "vitest";
import { applyFilters } from "@/lib/filters";
import type { Task } from "@/lib/types";
import type { TaskFilters } from "@/lib/filters";

describe("deadline period boundaries", () => {
  const now = new Date("2026-11-26T12:00:00");
  const base = {id:"a",number:1,status:"to_do",created_by:"u",deadline_at:"2026-11-25T12:00:00"} as Task;
  const params = {scope:"all",deadline:"today"} as TaskFilters;
  it("excludes yesterday from Today", () => {
    expect(applyFilters([base],params,"u",now)).toHaveLength(0);
  });
  it("excludes yesterday from the next-week view", () => {
    expect(applyFilters([base],{...params,deadline:"week"},"u",now)).toHaveLength(0);
  });
  it("includes today's deadline", () => {
    expect(applyFilters([{...base,deadline_at:"2026-11-26T15:00:00"}],params,"u",now)).toHaveLength(1);
  });
});
