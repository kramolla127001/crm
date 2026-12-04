// @vitest-environment jsdom
import { beforeEach, describe, expect, it } from "vitest";
import {
  normalizeSavedTaskFilters,
  readTaskListFilters,
  readTaskListScope,
  readTaskListView,
  saveTaskListFilters,
  saveTaskListScope,
  saveTaskListView,
} from "@/lib/task-view-preference";

describe("per-user task filter preferences", () => {
  beforeEach(() => window.localStorage.clear());

  const fullSelection = {
    number: "105",
    ld: "LD-225",
    category: "category-id",
    status: "creator_review" as const,
    initiator: "manager-id",
    executor: "creator-id",
    priority: "High" as const,
    deadline: "overdue" as const,
    showClosed: true,
    quick: "myTurn" as const,
  };

  it("saves and reloads every filter", () => {
    saveTaskListFilters("alice", fullSelection);
    expect(readTaskListFilters("alice")).toEqual(fullSelection);
  });

  it("isolates filters between users", () => {
    saveTaskListFilters("alice", fullSelection);
    expect(readTaskListFilters("bob")).toEqual({});
  });

  it("clears filters without resetting layout and My/All", () => {
    saveTaskListView("alice", "table");
    saveTaskListScope("alice", "mine");
    saveTaskListFilters("alice", fullSelection);

    saveTaskListFilters("alice", {});

    expect(readTaskListFilters("alice")).toEqual({});
    expect(readTaskListView("alice")).toBe("table");
    expect(readTaskListScope("alice")).toBe("mine");
  });

  it("removes explicitly cleared values while retaining other filters", () => {
    saveTaskListFilters("alice", fullSelection);
    saveTaskListFilters("alice", { ...fullSelection, status: undefined, showClosed: undefined, quick: undefined });
    expect(readTaskListFilters("alice")).not.toHaveProperty("status");
    expect(readTaskListFilters("alice")).not.toHaveProperty("showClosed");
    expect(readTaskListFilters("alice")).not.toHaveProperty("quick");
    expect(readTaskListFilters("alice")).toHaveProperty("category", "category-id");
  });

  it("keeps the quick filter independent from the saved view and scope",()=>{
    saveTaskListView("alice","table");
    saveTaskListScope("alice","mine");
    saveTaskListFilters("alice",{quick:"overdue",number:"102"});
    expect(readTaskListFilters("alice")).toEqual({quick:"overdue",number:"102"});
    expect(readTaskListView("alice")).toBe("table");
    expect(readTaskListScope("alice")).toBe("mine");
  });

  it("persists both independently selected quick tags and restores legacy single selections",()=>{
    saveTaskListFilters("alice",{quick:"both",status:"creator_review"});
    expect(readTaskListFilters("alice")).toEqual({quick:"both",status:"creator_review"});
    expect(normalizeSavedTaskFilters({quick:"myTurn"}).quick).toBe("myTurn");
    expect(normalizeSavedTaskFilters({quick:"overdue"}).quick).toBe("overdue");
    expect(normalizeSavedTaskFilters({quick:"both"}).quick).toBe("both");
  });

  it("rejects malformed stored values and non-filter parameters", () => {
    expect(normalizeSavedTaskFilters({
      number: "7",
      status: "made-up",
      priority: "critical",
      deadline: "tomorrow",
      quick: "made-up",
      showClosed: "true",
      scope: "all",
      view: "table",
    })).toEqual({ number: "7" });
  });
});
