import { PRIORITIES, MAIN_STATUSES } from "./types";
import type { TaskFilters } from "./filters";

/** User-specific list layout preference; navigation and refresh do not reset it. */
export type TaskListView = "kanban" | "table";

const keyFor = (userId: string) => `crm:task-list-view:${userId}`;

export function readTaskListView(userId: string): TaskListView {
  if (typeof window === "undefined") return "kanban";
  try {
    return window.localStorage.getItem(keyFor(userId)) === "table" ? "table" : "kanban";
  } catch {
    // Browsers may restrict storage; the list still remains usable.
    return "kanban";
  }
}

export function saveTaskListView(userId: string, view: TaskListView) {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(keyFor(userId), view);
  } catch {
    // URL search state still preserves the choice within this navigation.
  }
}

/** Remember the selected task ownership filter independently for each account. */
export type TaskListScope = "mine" | "all";

const scopeKeyFor = (userId: string) => `crm:task-list-scope:${userId}`;

export function readTaskListScope(userId: string): TaskListScope | null {
  if (typeof window === "undefined") return null;
  try {
    const value = window.localStorage.getItem(scopeKeyFor(userId));
    return value === "mine" || value === "all" ? value : null;
  } catch {
    return null;
  }
}

export function saveTaskListScope(userId: string, scope: TaskListScope) {
  if (typeof window === "undefined") return;
  try {
    window.localStorage.setItem(scopeKeyFor(userId), scope);
  } catch {
    // The URL still reflects the current selection when storage is unavailable.
  }
}


/** Other task filters, saved independently of the list layout and My/All scope. */
export type SavedTaskFilters = Partial<Omit<TaskFilters, "scope">>;

const filtersKeyFor = (userId: string) => `crm:task-list-filters:${userId}`;

/** Only recognized filter fields are persisted; never persist arbitrary URL parameters. */
export function normalizeSavedTaskFilters(value: unknown): SavedTaskFilters {
  if (!value || typeof value !== "object" || Array.isArray(value)) return {};
  const obj = value as Record<string, unknown>;
  const filters: SavedTaskFilters = {};

  for (const key of ["number", "ld", "category", "initiator", "executor"] as const) {
    const raw = obj[key];
    if (typeof raw === "string" && raw.trim()) filters[key] = raw;
  }
  if (typeof obj["status"] === "string" && (MAIN_STATUSES as readonly string[]).includes(obj["status"]))
    filters.status = obj["status"] as TaskFilters["status"];
  if (typeof obj["priority"] === "string" && (PRIORITIES as readonly string[]).includes(obj["priority"]))
    filters.priority = obj["priority"] as TaskFilters["priority"];
  if (obj["deadline"] === "overdue" || obj["deadline"] === "today" || obj["deadline"] === "week" || obj["deadline"] === "none")
    filters.deadline = obj["deadline"];
  if (obj["showClosed"] === true) filters.showClosed = true;
  if (obj["quick"] === "myTurn" || obj["quick"] === "overdue" || obj["quick"] === "both") filters.quick = obj["quick"];

  return filters;
}

export function readTaskListFilters(userId: string): SavedTaskFilters {
  if (typeof window === "undefined") return {};
  try {
    const raw = window.localStorage.getItem(filtersKeyFor(userId));
    return raw ? normalizeSavedTaskFilters(JSON.parse(raw)) : {};
  } catch {
    return {};
  }
}

export function saveTaskListFilters(userId: string, filters: SavedTaskFilters): void {
  if (typeof window === "undefined") return;
  try {
    const cleaned = normalizeSavedTaskFilters(filters);
    if (Object.keys(cleaned).length === 0) window.localStorage.removeItem(filtersKeyFor(userId));
    else window.localStorage.setItem(filtersKeyFor(userId), JSON.stringify(cleaned));
  } catch {
    // If storage is unavailable, current URL parameters and state still work.
  }
}
