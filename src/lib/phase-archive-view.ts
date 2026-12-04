import type {Category,Priority,Profile,Task,TaskStatus} from "./types";
import type {PhaseArchiveDetail,PhaseArchiveSummary} from "./api";
import {frozenArchiveRows,archiveColumnForPhase,aggregateColumnForPhase,workflowColumn} from "./workflow-columns";

/** Use the same department titles as the current workflow summary columns.
 * The archived phase stays immutable; only its user-facing label is derived.
 */
const ARCHIVE_PHASES=["styling","creator","design","testing"] as const;
export const ARCHIVE_PHASE_LABELS:Record<PhaseArchiveSummary["phase"],string>=
 Object.fromEntries(ARCHIVE_PHASES.map(phase=>[
  phase,workflowColumn(aggregateColumnForPhase(phase)).title,
 ])) as Record<PhaseArchiveSummary["phase"],string>;

export type ArchivedPhoto={
 id:string;
 path:string;
 filename:string;
 kind:string;
 version:number|null;
 created_at:string|null;
 /** Present in captured versions; absent in older archive formats. */
 slot_id?:string;
 created_by?:string;
 /** The selected current version at the time of this archive capture. */
 is_current?:boolean;
 /** Populated from live retention metadata when the archive is read. */
 file_purged_at?:string|null;
};

/** Treat the capture as the source of truth. Never merge fields from a live task. */
export function archiveSnapshotTask(
 archive:PhaseArchiveSummary,
 detail:PhaseArchiveDetail,
 profiles:readonly Profile[]=[],
 categories:readonly Category[]=[],
):Task {
 const snap=detail.task_snapshot;
 const ref=(key:string):string|null=>typeof snap[key]==="string"?snap[key] as string:null;
 const person=(key:string)=>profiles.find(p=>p.id===ref(key))??null;
 const category=categories.find(item=>item.id===(ref("category_id")??archive.category_id))??null;
 const priority:Priority=snap["priority"]==="High"||snap["priority"]==="Low"||snap["priority"]==="Medium"
  ? snap["priority"] as Priority : "Medium";
 const status:TaskStatus = isTaskStatus(snap["archive_status"]) ?
  snap["archive_status"] as TaskStatus : "completed";
 return {
  // Snapshot fields are never refreshed from the current task.
  ...snap,
  id:archive.task_id,
  number:typeof snap["number"]==="number"?snap["number"] as number:archive.number,
  ld_article:ref("ld_article")??archive.ld_article,
  priority,
  status,
  created_at:ref("created_at")??archive.captured_at,
  category,
  initiator:person("created_by"),
  manager:person("manager_id")??person("created_by"),
  secondary_manager:person("secondary_manager_id"),
  creator:person("creator_id"),
  stylist:person("stylist_id"),
  designer:person("designer_id"),
 } as Task;
}

const VALID_STATUSES:readonly string[]=[
 "to_do","stylist","in_progress","review","rework","ready","testing",
 "design","design_review","design_rework","completed","cancelled",
];
function isTaskStatus(v:unknown):v is TaskStatus{
 return typeof v==="string"&&VALID_STATUSES.includes(v);
}

/** Only versions already captured in this run can appear in the archive. */
export function archivePhotos(detail:PhaseArchiveDetail):ArchivedPhoto[] {
 return frozenArchiveRows(detail.file_versions,detail.captured_at)
  .map((row,index)=>({
   id:typeof row["version_id"]==="string"?row["version_id"]:String(index),
   path:typeof row["path"]==="string"?row["path"]:"",
   filename:typeof row["filename"]==="string"?row["filename"]:"Фотография",
   kind:typeof row["kind"]==="string"?row["kind"]:"other",
   version:typeof row["version_number"]==="number"?row["version_number"]:null,
   created_at:typeof row["created_at"]==="string"?row["created_at"]:null,
   ...(typeof row["slot_id"]==="string"?{slot_id:row["slot_id"]}:{}),
   ...(typeof row["created_by"]==="string"?{created_by:row["created_by"]}:{}),
   ...(typeof row["is_current"]==="boolean"?{is_current:row["is_current"]}:{}),
   ...(typeof row["file_purged_at"]==="string"?{file_purged_at:row["file_purged_at"]}:{}),
  })).filter(row=>row.path.length>0);
}

/** Snapshot SQL stores every revision; one tile represents one physical slot.
 * The history remains captured and immutable, with no later live-task reads.
 */
export interface ArchivedPhotoGroup {
 slotKey:string;
 photo:ArchivedPhoto;
 versions:ArchivedPhoto[];
}
export function groupArchivedPhotoVersions(
 photos:readonly ArchivedPhoto[],
):ArchivedPhotoGroup[] {
 const bySlot=new Map<string,ArchivedPhoto[]>();
 for(const photo of photos){
  const slotKey=photo.slot_id??photo.id;
  const group=bySlot.get(slotKey);
  if(group)group.push(photo);
  else bySlot.set(slotKey,[photo]);
 }
 return [...bySlot].map(([slotKey,rows])=>{
  const versions=[...rows].sort((a,b)=>
   (b.version??0)-(a.version??0) ||
    (b.created_at??"").localeCompare(a.created_at??""));
  return {slotKey,photo:versions.find(version=>version.is_current)??versions[0]!,versions};
 });
}

export function archiveStatusLabel(archive:PhaseArchiveSummary):string {
 return ARCHIVE_PHASE_LABELS[archive.phase]+": Готово";
}

export function archiveStageId(archive:PhaseArchiveSummary):string {
 return archiveColumnForPhase(archive.phase)??"";
}
