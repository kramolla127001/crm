import { createFileRoute, redirect } from "@tanstack/react-router";
import type { TaskFilters } from "@/lib/filters";
import { MAIN_STATUSES, type MainStatus } from "@/lib/types";
import type { TaskListView, TaskListScope } from "@/lib/task-view-preference";

interface TasksSearch extends Partial<Omit<TaskFilters, "scope">> {
  view?: TaskListView | undefined;
  scope?: TaskListScope | undefined;
}

const str = (v: unknown) => (typeof v === "string" && v ? v : undefined);

// Compatibility redirect for old bookmarks. No legacy workspace is mounted.
export const Route = createFileRoute("/_app/tasks")({
  beforeLoad: () => { throw redirect({ to: "/requests", replace: true }); },
  validateSearch: (s: Record<string, unknown>): TasksSearch => ({
    view: s["view"] === "table" || s["view"] === "kanban" ? s["view"] : undefined,
    scope: s["scope"] === "all" || s["scope"] === "mine" ? s["scope"] : undefined,
    number: str(s["number"]),
    ld: str(s["ld"]),
    category: str(s["category"]),
    status: (MAIN_STATUSES as readonly string[]).includes(String(s["status"])) ? (s["status"] as MainStatus) : undefined,
    initiator: str(s["initiator"]),
    executor: str(s["executor"]),
    priority: ["Low", "Medium", "High"].includes(String(s["priority"])) ? (s["priority"] as TaskFilters["priority"]) : undefined,
    deadline: ["overdue", "today", "week", "none"].includes(String(s["deadline"])) ? (s["deadline"] as TaskFilters["deadline"]) : undefined,
    showClosed: s["showClosed"] === true || s["showClosed"] === "true" ? true : undefined,
    quick: s["quick"] === "myTurn" || s["quick"] === "overdue" || s["quick"] === "both" ? s["quick"] : undefined,
  }),
  component: () => null,
});

