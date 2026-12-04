import type {TaskStatus} from "./types";

/**
 * Visual sequence for historical activity sections only.
 * Role-specific Kanban columns and task access are not defined here.
 * The real workflow status enum remains for task transitions.
 */
export const KANBAN_STATUS_ORDER:readonly TaskStatus[]=[
 "to_do","stylist","in_progress","review","ready","testing",
 "design","design_review","completed","cancelled",
];

/** Limit lengthy closed columns while preserving every row in the table. */
export const CLOSED_KANBAN_CARD_LIMIT=15;
export function visibleKanbanColumnCards<T extends {number:number}>(
 items:readonly T[],column:TaskStatus,
):readonly T[] {
 return column==="completed"||column==="cancelled"
  ? [...items].sort((a,b)=>b.number-a.number).slice(0,CLOSED_KANBAN_CARD_LIMIT)
  : items;
}
