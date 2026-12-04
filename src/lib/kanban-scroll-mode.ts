/** Stored in each user's CRM profile, never shared between accounts. */
export type KanbanScrollMode="columns"|"page";
export function normalizeKanbanScrollMode(value:unknown):KanbanScrollMode{
 return value==="page"?"page":"columns";
}
export function isKanbanPageScroll(isTaskList:boolean,view:string|undefined,mode:unknown):boolean{
 return isTaskList&&view==="kanban"&&normalizeKanbanScrollMode(mode)==="page";
}
