import { describe, expect, it } from "vitest";
import { testingCompletionPayload } from "@/lib/testing-completion";

describe("Direct testing completion without an extra dialog", () => {
  it("uses safe defaults when finishing without user input", () => {
    expect(testingCompletionPayload({})).toEqual({
      used_main: false, notes: "",
    });
  });

  it("preserves separately saved testing notes when finishing with one click", () => {
    expect(testingCompletionPayload({
      used_main: false, notes: " Проверено, замечаний нет ",
    })).toEqual({
      used_main: false, notes: "Проверено, замечаний нет",
    });
  });

  it("does not forward obsolete CTR metrics even from an outdated client", () => {
    const legacy = {
      used_main: true, notes: "Завершено",
      ctr_best: "15.5", ctr_worst: "7.3",
    };
    expect(testingCompletionPayload(legacy)).toEqual({
      used_main: true, notes: "Завершено",
    });
    expect(JSON.stringify(testingCompletionPayload(legacy))).not.toMatch(/ctr_/i);
  });
});
