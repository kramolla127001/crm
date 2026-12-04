import { MAIN_STATUSES,type Task,type TaskStatus,type MainStatus } from "./types";

/** Role-configured access columns, separate from database task statuses. */
export const WORKFLOW_COLUMNS = [
 {id:"intake.todo",title:"К выполнению",group:"Общее",kind:"live"},
 {id:"manager.styling",title:"У стилиста",group:"Сводные этапы",kind:"aggregate"},
 {id:"styling.queue",title:"К выполнению",group:"Стилизация",kind:"live"},
 {id:"styling.active",title:"В работе",group:"Стилизация",kind:"live"},
 {id:"styling.done",title:"Готово",group:"Стилизация",kind:"archive"},
 {id:"manager.creator",title:"У креатора",group:"Сводные этапы",kind:"aggregate"},
 {id:"creator.active",title:"В работе",group:"AI-креатор",kind:"live"},
 {id:"creator.review",title:"Проверка/Доработка",group:"AI-креатор",kind:"live"},
 {id:"creator.done",title:"Готово",group:"AI-креатор",kind:"archive"},
 {id:"manager.design",title:"У дизайнера",group:"Сводные этапы",kind:"aggregate"},
 {id:"design.queue",title:"К выполнению",group:"Дизайн",kind:"live"},
 {id:"design.active",title:"В работе",group:"Дизайн",kind:"live"},
 {id:"design.review",title:"Проверка/Доработка",group:"Дизайн",kind:"live"},
 {id:"design.done",title:"Готово",group:"Дизайн",kind:"archive"},
 {id:"manager.testing",title:"У тестировщика",group:"Сводные этапы",kind:"aggregate"},
 {id:"testing.queue",title:"К тестированию",group:"Тестирование",kind:"live"},
 {id:"testing.active",title:"В работе",group:"Тестирование",kind:"live"},
 {id:"testing.done",title:"Готово",group:"Тестирование",kind:"archive"},
 {id:"global.completed",title:"Завершено",group:"Общее",kind:"live"},
 {id:"global.cancelled",title:"Отменено",group:"Общее",kind:"live"},
] as const;

export type WorkflowColumnId = typeof WORKFLOW_COLUMNS[number]["id"];

/**
 * Stable column identity -> LD LATTE palette role. Theme values are defined
 * centrally in styles.css; a user's role or board position never changes it.
 * A theme switch replaces only the underlying official brand value.
 */
export const WORKFLOW_COLUMN_DOT_COLORS: Readonly<Record<WorkflowColumnId,string>> = {
 "intake.todo":"var(--muted-foreground)",
 "manager.styling":"var(--primary)",
 "styling.queue":"var(--accent-border)",
 "styling.active":"var(--primary-hover)",
 "styling.done":"var(--tone-success)",
 "manager.creator":"var(--tone-info)",
 "creator.active":"var(--tone-info)",
 "creator.review":"var(--tone-warn)",
 "creator.done":"var(--tone-success)",
 "manager.design":"var(--primary)",
 "design.queue":"var(--accent-border)",
 "design.active":"var(--primary-active)",
 "design.review":"var(--tone-warn)",
 "design.done":"var(--tone-success)",
 "manager.testing":"var(--text-secondary)",
 "testing.queue":"var(--muted-foreground)",
 "testing.active":"var(--tone-info)",
 "testing.done":"var(--tone-success)",
 "global.completed":"var(--tone-success)",
 "global.cancelled":"var(--tone-danger)",
};

/** Nine user-facing parent statuses; *.done columns remain historical snapshots. */
export const MAIN_STATUS_LABELS:Record<MainStatus,string> = {
 to_do:"К выполнению",
 styling:"В работе (стилист)",
 creator_work:"В работе (креатор)",
 creator_review:"Проверка / Доработка (креатор)",
 design_work:"В работе (дизайнер)",
 design_review:"Проверка / Доработка (дизайнер)",
 testing_work:"В работе (тестировщик)",
 completed:"Завершено",
 cancelled:"Отменено",
};
export const MAIN_STATUS_STAGES:Record<MainStatus,readonly WorkflowColumnId[]> = {
 to_do:["intake.todo"],
 styling:["styling.queue","styling.active"],
 creator_work:["creator.active"],
 creator_review:["creator.review"],
 design_work:["design.queue","design.active"],
 design_review:["design.review"],
 testing_work:["testing.queue","testing.active"],
 completed:["global.completed"],
 cancelled:["global.cancelled"],
};
/** A manager summary contains exactly the main statuses assigned to its area. */
export const MAIN_STATUS_SUMMARY:Partial<Record<MainStatus,WorkflowColumnId>> = {
 styling:"manager.styling",
 creator_work:"manager.creator",creator_review:"manager.creator",
 design_work:"manager.design",design_review:"manager.design",
 testing_work:"manager.testing",
};
export function mainStatusForStage(stage:WorkflowColumnId):MainStatus {
 for(const [status,ids] of Object.entries(MAIN_STATUS_STAGES) as [MainStatus,readonly WorkflowColumnId[]][])
  if(ids.includes(stage))return status;
 throw new Error("Archive/summary column is not a live task status: "+stage);
}
export type WorkflowPhase = "styling"|"creator"|"design"|"testing";
export type PhaseState = "queued"|"active"|"review"|"rework"|"done"|"cancelled";

export const WORKFLOW_COLUMN_IDS:readonly WorkflowColumnId[] =
 WORKFLOW_COLUMNS.map(column=>column.id);

export const DEFAULT_WORKFLOW_COLUMNS: Record<string,readonly WorkflowColumnId[]> = {
 superuser:WORKFLOW_COLUMN_IDS,
 production_head:WORKFLOW_COLUMN_IDS,
 sales_head:["intake.todo","manager.styling","manager.creator","manager.design","manager.testing","testing.queue","testing.active","testing.done","global.completed","global.cancelled"],
 sales_manager:["intake.todo","manager.styling","manager.creator","manager.design","manager.testing","testing.queue","testing.active","testing.done","global.completed","global.cancelled"],
 // Three own columns plus creator.review for the stylist's independent AI conclusion.
 stylist:["styling.queue","styling.active","styling.done","creator.review","global.cancelled"],
 creator:["intake.todo","manager.styling","creator.active","creator.review","creator.done","global.cancelled"],
 designer:["design.queue","design.active","design.review","design.done","global.cancelled"],
 pending:[],
 technical_specialist:[],
};

export type WorkflowTask = Pick<Task,"status"|"category"|"stylist_id"|"creator_id"|"designer_id"|"workflow_stage_id">;

/** A unique, persisted stage for each live non-summary column.
 * Departmental Done stages are stored on immutable phase snapshots instead. */
export function workflowStageForTask(task:WorkflowTask):WorkflowColumnId {
 let derived:WorkflowColumnId;
 switch(task.status) {
 case "to_do":derived="intake.todo";break;
 case "stylist":derived=(task.workflow_stage_id==="styling.queue"||task.workflow_stage_id==="styling.active")
   ?task.workflow_stage_id:task.stylist_id?"styling.active":"styling.queue";break;
 case "in_progress":derived="creator.active";break;
 case "review":case "rework":derived="creator.review";break;
 case "ready":derived=task.category?.route==="design"?"design.queue"
   :task.category?.route==="testing"?"testing.queue"
   :task.workflow_stage_id==="design.queue"?"design.queue":"testing.queue";break;
 case "design":derived="design.active";break;
 case "design_review":case "design_rework":derived="design.review";break;
 case "testing":derived="testing.active";break;
 case "completed":derived="global.completed";break;
 case "cancelled":derived="global.cancelled";break;
 default:return assertNeverStatus(task.status);
 }
 // A stale query cache never overrides the server-compatible business stage.
 return task.workflow_stage_id===derived ? task.workflow_stage_id as WorkflowColumnId : derived;
}

/** The queued "К выполнению" columns share parent statuses with active work.
 * Use the actual column rather than task.status when restricting uploads.
 */
export function isPreparationTaskStage(task:WorkflowTask):boolean {
 const column=workflowStageForTask(task);
 return column==="intake.todo" || column==="styling.queue" ||
  column==="design.queue" || column==="testing.queue";
}

/** Only the initial intake permits manager references; all later queues
 * must remain read-only for uploads, regardless of role or override grants.
 */
export function isQueuedTaskStage(task:WorkflowTask):boolean {
 return isPreparationTaskStage(task) && task.status!=="to_do";
}

/** The same canonical main-status mapping used by PostgreSQL's main_status. */
export function mainStatusForTask(task:WorkflowTask):MainStatus {
 return mainStatusForStage(workflowStageForTask(task));
}
/** Group selectable substages under the nine user-facing main statuses. */
export function mainStatusForOption(value:string,task:WorkflowTask):MainStatus {
 if(value==="styling.queue"||value==="styling.active")return "styling";
 if(value==="route.styling")return "styling";
 if(value==="claim.creator")return "creator_work";
 if(value==="claim.design")return "design_work";
 if(value==="design.queue")return "design_work";
 if(value==="testing.queue")return "testing_work";
 const status=value as TaskStatus;
 const same=status===task.status;
 const stageId=same?task.workflow_stage_id:null;
 return mainStatusForTask({
  status,...(task.category!==undefined?{category:task.category}:{}),
  stylist_id:same?task.stylist_id:null,
  ...(stageId!==undefined?{workflow_stage_id:stageId}:{}),
  creator_id:null,designer_id:null,
 });
}
export function statusOptionsByMainStatus<T extends {value:string}>(
 options:readonly T[],task:WorkflowTask,
):{main:MainStatus;options:T[]}[] {
 return MAIN_STATUSES.map(main=>({
  main,options:options.filter(option=>mainStatusForOption(option.value,task)===main),
 })).filter(group=>group.options.length>0);
}

/** Human-readable status of the exact personal column, not the coarse process phase. */
export function workflowStageLabel(task:WorkflowTask):string {
 const stage=workflowColumn(workflowStageForTask(task));
 return stage.group==="Общее"?stage.title:`${stage.group}: ${stage.title}`;
}

/** A new request enters one shared intake column used by both managers and creators.
 * A task is never duplicated in the database; managerial aggregate views may still
 * show the same active task elsewhere after work has started. */
export function liveColumnsForTask(task:WorkflowTask):WorkflowColumnId[] {
 const stage=workflowStageForTask(task);
 const summary=MAIN_STATUS_SUMMARY[mainStatusForStage(stage)];
 return summary?[stage,summary]:[stage];
}

function assertNeverStatus(status:never):never {
 throw new Error("Unknown task status: "+String(status));
}

export interface PhaseArchiveReference {
 run_id:string;
 task_id:string;
 phase:WorkflowPhase;
 iteration:number;
 assignee_id:string|null;
 captured_at:string;
}

/** A frozen archive appears in its original department's Done column. */
export function archiveColumnForPhase(phase:WorkflowPhase):WorkflowColumnId|null {
 if(phase==="styling")return "styling.done";
 if(phase==="creator")return "creator.done";
 if(phase==="design")return "design.done";
 if(phase==="testing")return "testing.done";
 return null;
}

/** Aggregate columns are shared views of current departmental work only.
 * Frozen completed phase runs are visible exclusively in personal Done archives. */
export function aggregateColumnForPhase(phase:WorkflowPhase):WorkflowColumnId {
 if(phase==="styling")return "manager.styling";
 if(phase==="creator")return "manager.creator";
 if(phase==="design")return "manager.design";
 return "manager.testing";
}

export function isWorkflowColumn(value:string):value is WorkflowColumnId {
 return WORKFLOW_COLUMN_IDS.some(column=>column===value);
}

export function columnsForRole(role:string, configured:readonly string[]|null|undefined):WorkflowColumnId[] {
 if(role==="superuser")return [...WORKFLOW_COLUMN_IDS];
 // No accidental fallback to all columns if settings have not loaded.
 if(!configured)return [];
 return WORKFLOW_COLUMN_IDS.filter(id=>configured.includes(id));
}

/** Used by role manager: stable, validated storage order. */
export function normalizeWorkflowColumns(input:readonly string[]):WorkflowColumnId[] {
 return WORKFLOW_COLUMN_IDS.filter(column=>input.includes(column));
}

export function workflowStatusLabel(status:TaskStatus):string {
 switch(status){
 case "review":case "design_review":return "На проверке";
 case "rework":case "design_rework":return "На доработке";
 case "stylist":return "У стилиста";
 case "testing":return "Тестирование";
 case "completed":return "Завершено";
 case "cancelled":return "Отменено";
 default:return "В работе";
 }
}

export type WorkflowColumnKind = "live"|"archive"|"aggregate";
export function workflowColumn(id:WorkflowColumnId){
 return WORKFLOW_COLUMNS.find(column=>column.id===id)!;
}

/** Presentation-only alias for the FIRST shared intake column for stylists.
 * The dedicated styling queue remains "К выполнению"; neither stored workflow
 * identifiers nor other roles' column headings are changed.
 */
export function workflowColumnTitleForRole(id:WorkflowColumnId,role:string):string {
 if(id==="intake.todo"&&role==="stylist")return "Черновик";
 return workflowColumn(id).title;
}
export function isArchiveColumn(id:WorkflowColumnId):boolean {
 return workflowColumn(id).kind==="archive";
}

/** Statuses whose live tasks may appear in a column (for filters and header tone). */
export const COLUMN_STATUSES:Record<WorkflowColumnId,readonly TaskStatus[]> = {
 "intake.todo":["to_do"],
 "styling.queue":["stylist"],"styling.active":["stylist"],"styling.done":[],
 "creator.active":["in_progress"],
 "creator.review":["review","rework"],"creator.done":[],
 "design.queue":["ready"],"design.active":["design"],
 "design.review":["design_review","design_rework"],"design.done":[],
 "testing.queue":["ready"],"testing.active":["testing"],"testing.done":[],
 "manager.styling":["stylist"],
 "manager.creator":["in_progress","review","rework"],
 "manager.design":["ready","design","design_rework","design_review"],
 "manager.testing":["ready","testing"],
 "global.completed":["completed"],"global.cancelled":["cancelled"],
};

/** A summary drop always targets its department's FIRST live personal stage.
 * It does not change permissions or allow drops into completed archives. */
export const AGGREGATE_DROP_DESTINATIONS:Partial<Record<WorkflowColumnId,WorkflowColumnId>> = {
 "manager.styling":"styling.queue",
 "manager.creator":"creator.active",
 "manager.design":"design.queue",
 "manager.testing":"testing.queue",
};

/** Resolve the requested status for a drop, including department summaries
 * that act as authorized handoff targets. Archives stay frozen. */
const DROP_STATUS:Partial<Record<WorkflowColumnId,TaskStatus>> = {
 "intake.todo":"to_do",
 "styling.queue":"stylist","styling.active":"stylist",
 "creator.active":"in_progress",
 "creator.review":"review",
 "design.queue":"ready","design.active":"design","design.review":"design_review",
 "testing.queue":"ready","testing.active":"testing",
 "global.completed":"completed","global.cancelled":"cancelled",
};
export function columnDropStatus(id:WorkflowColumnId):TaskStatus|null {
 const destination=AGGREGATE_DROP_DESTINATIONS[id]??id;
 return DROP_STATUS[destination]??null;
}

export function tasksForWorkflowColumn<T extends WorkflowTask>(tasks:readonly T[],id:WorkflowColumnId):T[] {
 if(isArchiveColumn(id))return [];
 return tasks.filter(task=>liveColumnsForTask(task).includes(id));
}

/** Muted stage marker inside department summaries.
 * Review/rework states already have a colored badge in TaskCard; showing a
 * second plain label would duplicate "На проверке" / "На доработке" for both
 * creator and designer. Keep queue and active-work stage hints unchanged.
 */
export function aggregateTaskStage(task:WorkflowTask,id:WorkflowColumnId):string|null {
 const stage=workflowStageForTask(task);
 if(MAIN_STATUS_SUMMARY[mainStatusForStage(stage)]!==id)return null;
 if(stage==="styling.queue"||stage==="design.queue")return "К выполнению";
 if(stage==="testing.queue")return "К тестированию";
 if(["review","rework","design_review","design_rework"].includes(task.status))
  return null;
 return "В работе";
}

/** Frozen completed-phase snapshots belong ONLY in the matching personal Done column.
 * Read-only manager aggregates reflect current work, never historical completions. */
export function archivesForColumn<T extends {phase:WorkflowPhase}>(archives:readonly T[],id:WorkflowColumnId):T[] {
 if(!isArchiveColumn(id))return [];
 return archives.filter(archive=>archiveColumnForPhase(archive.phase)===id);
}

/** Board columns after the closed toggle and status filter. */
export function visibleWorkflowColumns(
 columns:readonly WorkflowColumnId[],selectedMain?:MainStatus,showClosed=false,
):WorkflowColumnId[] {
 return columns.filter(id=>{
  if(selectedMain){
   const meta=workflowColumn(id);
   if(meta.kind==="archive")return false;
   if(meta.kind==="aggregate")
    return MAIN_STATUS_SUMMARY[selectedMain]===id;
   return MAIN_STATUS_STAGES[selectedMain].includes(id);
  }
  return showClosed||(id!=="global.completed"&&id!=="global.cancelled");
 });
}

type ArchiveRecord = Record<string,unknown>;
function recordTime(row:ArchiveRecord):number|null {
 const value=row["created_at"]??row["at"]??row["occurred_at"];
 if(typeof value!=="string")return null;
 const time=Date.parse(value);
 return Number.isNaN(time)?null:time;
}
/** Defensive client filter: a frozen archive never shows rows after its capture. */
export function frozenArchiveRows(
 rows:readonly ArchiveRecord[]|null|undefined, capturedAt:string, cutoffId?:number|null,
):ArchiveRecord[] {
 const limit=Date.parse(capturedAt);
 return (rows??[]).filter(row=>{
  const time=recordTime(row);
  if(time!==null&&!Number.isNaN(limit)&&time>limit)return false;
  const id=row["id"];
  if(cutoffId!=null&&typeof id==="number"&&id>cutoffId)return false;
  return true;
 });
}
