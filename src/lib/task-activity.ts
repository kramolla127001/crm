import { ACTION_LABELS,ASSET_KIND_LABELS,FIELD_LABELS,PRIORITY_LABELS,STATUS_LABELS } from "./labels";
import { TASK_STATUSES } from "./types";
import { fmtDateTime } from "./format";
import type { TaskActivityRecord,TaskComment,TaskStageComment,TaskStatus } from "./types";

export type ActivityEntry={
 id:string;
 actor_id:string|null;
 action:string;
 created_at:string;
 details:Record<string,unknown>|null;
 status:TaskStatus;
 source:"event"|"comment";
};
export type ActivityStage={
 id:string;
 status:TaskStatus;
 started_at:string;
 entries:ActivityEntry[];
};
const isStatus=(value:unknown):value is TaskStatus=>
 typeof value==="string"&&(TASK_STATUSES as readonly string[]).includes(value);
const record=(value:unknown):Record<string,unknown> | null =>
 value!==null&&typeof value==="object"&&!Array.isArray(value)?value as Record<string,unknown>:null;
const value=(item:TaskActivityRecord,key:"before"|"after")=>record(item.details?.[key])?.["status"];
/** Protect ordering from numeric BIGINT identifiers in older API responses. */
const compareIds=(left:unknown,right:unknown)=>{
 const a=String(left),b=String(right);
 // PostgreSQL BIGINT identifiers may exceed Number.MAX_SAFE_INTEGER.
 // Comparing their strings lexically would place "10" before "9".
 if(/^\d+$/.test(a)&&/^\d+$/.test(b)){
  const leftId=BigInt(a),rightId=BigInt(b);
  return leftId<rightId?-1:leftId>rightId?1:0;
 }
 return a.localeCompare(b);
};

export function buildTaskActivity(
 events:readonly TaskActivityRecord[],
 comments:readonly TaskComment[],
 taskStatus:TaskStatus,
 createdAt:string,
):ActivityStage[] {
 const combined=[
  ...events.map(event=>({...event,id:String(event.id),source:"event" as const})),
  ...comments.map(comment=>({
   id:comment.id,actor_id:comment.author_id,created_at:comment.created_at,
   action:"comment",details:{payload:{comment:comment.body}},source:"comment" as const,
  })),
 ].sort((a,b)=>a.created_at.localeCompare(b.created_at)||
   (a.source==="event"&&b.source==="comment"?-1:a.source==="comment"&&b.source==="event"?1:compareIds(a.id,b.id)));
 const groups:ActivityStage[]=[];
 let current:TaskStatus="to_do";
 for(const item of combined){
  const before=item.source==="event"?value(item,"before"):null;
  const after=item.source==="event"?value(item,"after"):null;
  if(isStatus(before))current=before;
  const stage:TaskStatus=current;
  const last=groups[groups.length-1];
  if(!last||last.status!==stage)groups.push({
   id:`${item.id}:${stage}`,status:stage,started_at:item.created_at,entries:[],
  });
  groups[groups.length-1]!.entries.push({
   id:item.id,actor_id:item.actor_id,action:item.action,
   details:item.details,created_at:item.created_at,source:item.source,status:stage,
  });
  if(isStatus(after)){
   if(after!==stage){
    // The transition event belongs to the old stage; its timestamp marks
    // when the new stage began, including if no events follow it.
    groups.push({
     id:`entered:${item.id}:${after}`,status:after,
     started_at:item.created_at,entries:[],
    });
   }
   current=after;
  }
 }
 // A transition opens a new stage even before a worker has done anything there.
 if(!groups.length||groups[groups.length-1]!.status!==taskStatus){
  groups.push({
   id:`current:${taskStatus}`,status:taskStatus,
   started_at:groups.length?combined[combined.length-1]!.created_at:createdAt,
   entries:[],
  });
 }
 // Stages keep their existing newest-first order; events inside a stage
 // follow the actual chronology from earliest at the top to latest at the bottom.
 return groups.reverse().map(group=>({...group,entries:group.entries.slice()}));
}

/**
 * The task modal shows only the most recent visit to each workflow status.
 * Earlier visits and all their events remain in History and JSON Logs.
 * buildTaskActivity already returns newest visits first.
 */
export function latestStageVisits(stages: readonly ActivityStage[]): ActivityStage[] {
 const seen=new Set<TaskStatus>();
 return stages.filter(stage=>{
  if(seen.has(stage.status))return false;
  seen.add(stage.status);
  return true;
 });
}

/** Display only the reviewer reason that opened this exact rework visit.
 * AI and design rework use their respective rejection events, never a previous
 * cycle's comment (or a reason belonging to the other kind of review).
 * The transition event belongs to the preceding verification stage.
 */
export function reworkReasonForStage(
 stage: Pick<ActivityStage,"id"|"status">,
 events: readonly TaskActivityRecord[],
): {reason:string;actorId:string|null;createdAt:string}|null {
 const action=stage.status==="rework"?"reject_ai":
  stage.status==="design_rework"?"reject_design":null;
 if(!action)return null;
 const prefix="entered:",suffix=`:${stage.status}`;
 if(!stage.id.startsWith(prefix)||!stage.id.endsWith(suffix))return null;
 const eventId=stage.id.slice(prefix.length,-suffix.length);
 const decision=events.find(event=>String(event.id)===eventId&&event.action===action);
 if(!decision)return null;
 const next=record(decision.details?.["after"]);
 const reason=record(decision.details?.["payload"])?.["reason"];
 if(next?.["status"]!==stage.status||typeof reason!=="string"||!reason.trim())return null;
 return {reason:reason.trim(),actorId:decision.actor_id,createdAt:decision.created_at};
}

/** Reason belonging to the exact event that opened the Cancelled stage.
 * Never re-use a prior cancellation reason or an unrelated status change.
 * The source is the presentation-safe task_activity API, not privileged logs.
 */
export function cancellationReasonForStage(
 stage:Pick<ActivityStage,"id"|"status">,
 events:readonly TaskActivityRecord[],
): {reason:string;actorId:string|null;createdAt:string}|null {
 if(stage.status!=="cancelled")return null;
 const prefix="entered:",suffix=":cancelled";
 if(!stage.id.startsWith(prefix)||!stage.id.endsWith(suffix))return null;
 const eventId=stage.id.slice(prefix.length,-suffix.length);
 const decision=events.find(item=>String(item.id)===eventId &&
   ["cancel","change_status","status_change"].includes(item.action));
 if(!decision)return null;
 const after=record(decision.details?.["after"]);
 const reason=record(decision.details?.["payload"])?.["reason"];
 if(after?.["status"]!=="cancelled"||typeof reason!=="string"||!reason.trim())return null;
 return {reason:reason.trim(),actorId:decision.actor_id,createdAt:decision.created_at};
}

/** Presentation-only aggregate. The audit events remain unchanged in PostgreSQL. */
export type ActivityTimelineEntry = ActivityEntry & {
 groupedUploads?: readonly ActivityEntry[];
};

/**
 * Keep one upload row per lifecycle stage even when other events or comments
 * occur between uploads. Place the row at the actual last uploaded version.
 * Do not merge repeated visits to the same status: callers pass a single stage.
 */
export function groupStagePhotoUploads(
 entries:readonly ActivityEntry[],
 uploadedAt?:(entry:ActivityEntry)=>string|null|undefined,
):ActivityTimelineEntry[] {
 // Re-selecting an already-uploaded version is not another file upload.
 const isUpload=(entry:ActivityEntry)=>entry.source==="event"&&
  entry.action==="asset_version"&&entry.details?.["mode"]!=="reselect";
 const photos=entries.filter(isUpload);
 if(!photos.length)return [...entries];
 const timestamp=(entry:ActivityEntry)=>uploadedAt?.(entry)||entry.created_at;
 const latest=photos.reduce((last,entry)=>{
  const when=timestamp(entry),lastWhen=timestamp(last);
  return when>lastWhen || (when===lastWhen&&compareIds(entry.id,last.id)>0)?entry:last;
 });
 const actors=new Set(photos.map(entry=>entry.actor_id));
 const group:ActivityTimelineEntry={
  ...latest,
  id:`photo-uploads:${photos.map(entry=>entry.id).sort().join(":")}`,
  actor_id:actors.size===1?latest.actor_id:null,
  action:"photo_upload_group",
  created_at:timestamp(latest),
  details:{count:photos.length},
  groupedUploads:photos,
 };
 return [...entries.filter(entry=>!isUpload(entry)),group]
  .sort((a,b)=>a.created_at.localeCompare(b.created_at)||a.id.localeCompare(b.id));
}

/** A single activity event with its historical status and visit to that status. */
export interface FlatHistoryEntry {
 stage_id:string;
 status:TaskStatus;
 entry:ActivityTimelineEntry;
}

/**
 * Flatten stage accordions into a chronological history without changing
 * their grouping. Only server-sanitized events are used for History and Logs;
 * comments are displayed separately in their own tab.
 */
export function flattenTaskHistory(
 stages:readonly ActivityStage[],
 uploadedAt?:(entry:ActivityEntry)=>string|null|undefined,
):FlatHistoryEntry[] {
 return stages.flatMap(stage=>
  groupStagePhotoUploads(stage.entries,uploadedAt)
   .filter(entry=>entry.source==="event")
   .map(entry=>({stage_id:stage.id,status:stage.status,entry}))
 ).sort((a,b)=>a.entry.created_at.localeCompare(b.entry.created_at) ||
   a.stage_id.localeCompare(b.stage_id) || compareIds(a.entry.id,b.entry.id));
}

/** Comments remain permission-filtered and keep their historical status. */
export function flattenTaskComments(stages:readonly ActivityStage[]):FlatHistoryEntry[] {
 return stages.flatMap(stage=>stage.entries
  .filter(entry=>entry.source==="comment")
  .map(entry=>({stage_id:stage.id,status:stage.status,entry}))
 ).sort((a,b)=>a.entry.created_at.localeCompare(b.entry.created_at) ||
   a.stage_id.localeCompare(b.stage_id) || a.entry.id.localeCompare(b.entry.id));
}

/**
 * Aggregate comments from every visit to every stage, retaining the status
 * and visit identifier. They are never merged with task-level comments.
 */
export function flattenStageComments(
 stages: readonly ActivityStage[], comments: readonly TaskStageComment[],
): FlatHistoryEntry[] {
 const byId=new Map(stages.map(stage=>[stage.id,stage]));
 return comments.flatMap(comment=>{
  const stage=byId.get(comment.stage_id);
  if(!stage)return []; // Do not mislabel orphaned stage comments.
  return [{
   stage_id:stage.id,status:stage.status,
   entry:{
    id:comment.id,actor_id:comment.author_id,action:"comment",
    created_at:comment.created_at,details:{payload:{comment:comment.body}},
    source:"comment" as const,status:stage.status,
   },
  }];
 }).sort((a,b)=>a.entry.created_at.localeCompare(b.entry.created_at)
  || a.stage_id.localeCompare(b.stage_id)||a.entry.id.localeCompare(b.entry.id));
}

/**
 * Logs represent exactly the events visible in the flat History tab.
 * Audit details originate from the already-sanitized task_activity response.
 * Do not expose URLs, DB snapshots or raw service credentials.
 */
export function historyLogRecords(history:readonly FlatHistoryEntry[]) {
 return history.map(({stage_id,status,entry})=>({
  id:entry.id,
  stage_id,
  status,
  action:entry.action,
  actor_id:entry.actor_id,
  created_at:entry.created_at,
  details:entry.details,
  ...(entry.groupedUploads?{
   uploads:entry.groupedUploads.map(upload=>({
    id:upload.id,
    action:upload.action,
    actor_id:upload.actor_id,
    created_at:upload.created_at,
    details:upload.details,
   })),
  }:{}),
 }));
}

/** Status transitions are presented as two colored badges in the task history.
 * Values come only from the sanitized before/after status fields. */
export function activityStatusTransition(item:Pick<ActivityEntry,"details">):
 {from:TaskStatus;to:TaskStatus}|null {
 const before=record(item.details?.["before"])?.["status"];
 const after=record(item.details?.["after"])?.["status"];
 return isStatus(before)&&isStatus(after)&&before!==after
  ?{from:before,to:after}
  :null;
}

export interface ActivityDetail { label:string; value:string }

/** Empty optional audit values should not produce visible history fields. */
function hasActivityValue(v:unknown):boolean {
 if(v===null||v===undefined)return false;
 if(typeof v==="string")return v.trim().length>0&&v.trim()!=="—";
 if(Array.isArray(v))return v.some(hasActivityValue);
 if(typeof v==="object")return Object.values(v as Record<string,unknown>).some(hasActivityValue);
 return true; // In particular, false and 0 are meaningful values.
}

function display(key:string,v:unknown):string {
 if(v===null||v===undefined)return "—";
 if(Array.isArray(v)){
  const filled=v.filter(hasActivityValue);
  return key==="slot_ids"?`${filled.length} фото`:filled.map(value=>typeof value==="string"?value.trim():String(value)).join(", ");
 }
 if(typeof v==="boolean")return v?"Да":"Нет";
 if(["started_at","completed_at","deadline_at"].includes(key)&&typeof v==="string")return fmtDateTime(v);
 if(key==="status"&&isStatus(v))return STATUS_LABELS[v];
 if(key==="priority"&&typeof v==="string"&&v in PRIORITY_LABELS)return PRIORITY_LABELS[v as keyof typeof PRIORITY_LABELS];
 if(key==="reviewer_role"&&v==="stylist")return "Стилист";
 if(key==="reviewer_role"&&v==="manager")return "Руководитель";
 if(typeof v==="object")return JSON.stringify(v);
 return String(v).trim();
}

/** Display only sanitized event fields furnished by task_activity, never raw DB snapshots. */
export function activityDetails(item:ActivityEntry):ActivityDetail[] {
 const d=record(item.details)??{};
 const before=record(d["before"]),after=record(d["after"]),payload=record(d["payload"]);
 const result:ActivityDetail[]=[];
 if(isStatus(before?.["status"])&&isStatus(after?.["status"])&&before["status"]!==after["status"]){
  result.push({label:"Переход",value:`${STATUS_LABELS[before["status"]]} → ${STATUS_LABELS[after["status"]]}`});
 }
 if(typeof d["kind"]==="string"&&d["kind"] in ASSET_KIND_LABELS){
  result.push({label:"Материал",value:ASSET_KIND_LABELS[d["kind"] as keyof typeof ASSET_KIND_LABELS]});
 }
 if(typeof d["version"]==="number"&&Number.isFinite(d["version"])){
  result.push({label:"Версия",value:String(d["version"])});
 }
 if(d["mode"]==="hard"||d["mode"]==="soft"){
  result.push({label:"Удаление",value:d["mode"]==="hard"?"Без восстановления":"С сохранением истории"});
 }
 if(item.action==="stylist_bypass"){
  if(hasActivityValue(d["reason"]))result.push({
   label:"Причина отсутствия проверки стилистом",value:display("reason",d["reason"]),
  });
  if(hasActivityValue(d["decision"])&&typeof d["decision"]==="string")result.push({
   label:"Решение",value:ACTION_LABELS[d["decision"]]??d["decision"].trim(),
  });
 }
 if(payload){
  for(const [key,val] of Object.entries(payload)){
   if(key==="expected_version"||!hasActivityValue(val))continue;
   if(key==="status"&&isStatus(before?.["status"])&&isStatus(after?.["status"])&&before["status"]!==after["status"])continue;
   const label=item.action==="stylist_review"&&key==="checked"?"Утверждение всех AI-изображений":
    item.action==="stylist_review"&&key==="comment"?"Заключение":
    FIELD_LABELS[key]??({"slot_ids":"Фотографии","bypass_reason":"Причина отсутствия проверки стилистом"} as Record<string,string>)[key]??key;
   result.push({label,value:display(key,val)});
  }
 }
 return result.filter(detail=>hasActivityValue(detail.value));
}

export function activityTitle(action:string):string {
 return ACTION_LABELS[action]??action.replaceAll("_"," ");
}
