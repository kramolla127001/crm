// @vitest-environment jsdom
import { afterEach, describe, expect, it } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";
import { PriorityBadge, PriorityDot, PriorityIcon } from "@/components/common";
import { PRIORITY_LABELS } from "@/lib/labels";
import type { Priority } from "@/lib/types";

afterEach(cleanup);

const cases: { priority: Priority; tone: string }[] = [
  { priority: "Low", tone: "text-tone-success" },
  { priority: "Medium", tone: "text-tone-warn" },
  { priority: "High", tone: "text-tone-danger" },
];

describe("LD LATTE priority indicators preserve their original 16px silhouettes", () => {
  it.each(cases)("shows the $priority shape in the correct semantic theme tone", ({ priority, tone }) => {
    render(<PriorityIcon priority={priority} />);
    const icon = screen.getByRole("img", { name: `Приоритет: ${PRIORITY_LABELS[priority]}` });
    expect(icon).toHaveAttribute("viewBox", "0 0 16 16");
    expect(icon).toHaveClass("size-4", "shrink-0", tone);
    expect(icon.querySelector("path")).toHaveAttribute("fill", "currentColor");
  });

  it("uses the same theme-aware icons for task lists and task details", () => {
    const { container } = render(<>
      <PriorityDot priority="High" />
      <PriorityBadge priority="Medium" />
    </>);
    const icons = container.querySelectorAll("svg");
    expect(icons).toHaveLength(2);
    expect(icons[0]).toHaveClass("text-tone-danger");
    expect(icons[1]).toHaveClass("text-tone-warn");
    expect(screen.getByText("Средний")).toBeInTheDocument();
  });
});
