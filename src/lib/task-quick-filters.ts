/** Quick modes are independent of the standard list filters. */
import {isOverdue} from "./format";
import {applyFilters,type TaskFilters} from "./filters";
import {needsMyAction} from "./permissions";
import type {Profile,Task} from "./types";

export type TaskQuickFilter="myTurn"|"overdue";
export type TaskQuickSelection=TaskQuickFilter|"both";

/** Toggle each quick tag independently while preserving compact URL state. */
export function isQuickFilterSelected(selection:TaskQuickSelection|undefined,filter:TaskQuickFilter):boolean {
 return selection===filter||selection==="both";
}
export function toggleQuickFilter(selection:TaskQuickSelection|undefined,filter:TaskQuickFilter):TaskQuickSelection|undefined {
 if(selection==="both")return filter==="myTurn"?"overdue":"myTurn";
 if(selection===filter)return undefined;
 return selection?"both":filter;
}


export function tasksForQuickFilter(
 tasks:readonly Task[], me:Profile, quick:TaskQuickFilter,
):Task[] {
 return tasks.filter(task=>quick==="myTurn"
  ?needsMyAction(task,me)
  :isOverdue(task));
}

/** Counts are based on already access-controlled tasks, not current page filters. */
export function quickFilterCounts(tasks:readonly Task[],me:Profile) {
 return {
  myTurn:tasksForQuickFilter(tasks,me,"myTurn").length,
  overdue:tasksForQuickFilter(tasks,me,"overdue").length,
 };
}

/**
 * Apply the selected quick tags alongside the visible filter bar's other
 * fields. Scope is intentionally widened to "all": quick tags promise every
 * request visible to the role that needs action/is overdue, even when the
 * user previously selected the narrower "Мои" view.
 *
 * Other filters (number, category, deadline, status, priority, people) must
 * remain effective while the quick tag is active.
 */
export function applyQuickTaskFilters(
 tasks:readonly Task[], me:Profile, filters:TaskFilters, quick:TaskQuickSelection,
):Task[] {
 const narrowed=applyFilters([...tasks],{...filters,scope:"all"},me.id);
 return quick==="both"
  ?tasksForQuickFilter(tasksForQuickFilter(narrowed,me,"myTurn"),me,"overdue")
  :tasksForQuickFilter(narrowed,me,quick);
}
