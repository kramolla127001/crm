import { canEditTaskField, canAssignTaskField, canEditTaskDate } from "@/lib/permissions";
import { MANUAL_STATUS_OPTIONS } from "@/lib/manual-status-options";
import { toDatetimeLocal } from "@/lib/format";
import { val, type Values, type Field } from "./command-dialog";
import { testingCompletionPayload } from "@/lib/testing-completion";
import { aiRejectionFields, aiRejectionPayload, needsStylistBypassForStatusChange, stylistBypassField, stylistVerifiedCurrentCycle } from "@/lib/ai-review";
import { taskStatusDropdownLabel } from "@/lib/task-detail-selects";
import { statusOverrideReasonFields } from "@/lib/status-override-reason";
import type { TaskAction, Task, TaskStatus, Profile } from "@/lib/types";

export function actionFields(action:TaskAction,task:Task,profiles:{id:string;full_name:string|null;role:string;permissions?:string[]}[],statusTarget?:TaskStatus|null,actor?:Profile):Field[]{
 const reason:Field={name:"reason",label:"Причина",type:"textarea",required:true};
 const employees=(r:string)=>profiles.filter(p=>p.role===r || (r==="creator" && p.permissions?.includes("tasks.claim")) || (r==="designer" && p.permissions?.includes("design.submit")) || (r==="stylist" && p.permissions?.includes("styling.finish"))).map(p=>({value:p.id,label:p.full_name||p.id}));
 switch(action){
 case "change_status":
  if(statusTarget==="cancelled")
   return [{...reason,label:"Причина отмены"}];
  return [
  {name:"status",label:"Новый статус",type:"select",required:true,
   options:MANUAL_STATUS_OPTIONS.filter(status=>status!==task.status).map(status=>({value:status,label:taskStatusDropdownLabel(status,task,true)})),
   ...(statusTarget && MANUAL_STATUS_OPTIONS.some(status=>status===statusTarget) &&
        statusTarget!==task.status?{defaultValue:statusTarget}:{}),
   hint:"Обход обычного маршрута; изменение попадёт в историю."},
  ...statusOverrideReasonFields(),
  ...(!stylistVerifiedCurrentCycle(task) ? [{
   ...stylistBypassField(),
   showIf:(values:Values)=>needsStylistBypassForStatusChange(task,val.str(values["status"])),
  }] : []),
 ];
 case "set_stylist":return []; // Direct handoff to a shared, unassigned queue.
 case "stylist_review":return []; // Confirm directly in the gallery.
 case "reject_ai":return aiRejectionFields();
 case "approve_ai":return []; // Management approval runs directly; no dialog.
 case "assign":return ([{name:"creator_id",label:"Креатор",type:"select",options:employees("creator")},{name:"stylist_id",label:"Стилист",type:"select",options:employees("stylist")},{name:"designer_id",label:"Дизайнер",type:"select",options:employees("designer")}] as Field[])
  .filter(field=>!actor||canAssignTaskField(task,actor,field.name as "creator_id"|"stylist_id"|"designer_id"));
 case "reject_design":return [
  {name:"reason",label:"Причина доработки",type:"textarea",required:true,
   placeholder:"Опишите, что нужно исправить в выбранных макетах"},
 ];
 case "deadline":return [{name:"deadline_at",label:"Новый дедлайн",type:"datetime",required:true},reason];
 case "edit_dates":return ([
  {name:"started_at",label:"Дата начала работы",type:"datetime",defaultValue:toDatetimeLocal(task.started_at)},
  {name:"completed_at",label:"Дата завершения",type:"datetime",defaultValue:toDatetimeLocal(task.completed_at)}
 ] as Field[]).filter(field=>!actor||canEditTaskDate(task,actor,field.name as "started_at"|"completed_at"));
 case "cancel":return [{...reason,label:"Причина отмены"}];
 case "update":return ([
 {name:"ld_article",label:"Артикул",type:"text",defaultValue:task.ld_article??""},
 {name:"product_url",label:"Ссылка на товар",type:"url",defaultValue:task.product_url??""},
 {name:"description",label:"Описание",type:"textarea",defaultValue:task.description??""},
 {name:"priority",label:"Приоритет",type:"select",options:["Low","Medium","High"].map(x=>({value:x,label:x})),defaultValue:task.priority}
 ] as Field[]).filter(field=>!actor||canEditTaskField(task,actor,field.name as "ld_article"|"product_url"|"description"|"priority"));
 default:return [];
 }
}
export function payloadFor(action:TaskAction,v:Values,selected:string[],task:Task):Record<string,unknown>{
 const str=(key:string)=>val.str(v[key]);
 if(action==="change_status")return {status:str("status"),reason:str("reason"),
  bypass_reason:str("bypass_reason"),
  ...(str("workflow_stage_id")?{workflow_stage_id:str("workflow_stage_id")}:{})};
 if(action==="set_stylist")return {required:true};
 // This payload is only for an explicit workflow action dialog, never the assignee selector.
 if(action==="claim")return {advance:true};
 if(action==="claim_stylist")return task.status==="stylist"?{advance:true}:{};
 if(action==="claim_design")return {advance:true};
 if(action==="reject_ai")return aiRejectionPayload(selected,str("reason"));
 if(action==="reject_design")return {slot_ids:selected,reason:str("reason"),comment:str("comment")};
 if(action==="approve_ai")return {};
 if(action==="stylist_review")return {checked:true};
 if(action==="finish_test")return testingCompletionPayload({ ...v, notes:task.testing_notes??"" });
 if(action==="assign")return {...(str("creator_id")?{creator_id:str("creator_id")}:{}),...(str("stylist_id")?{stylist_id:str("stylist_id")}:{}),...(str("designer_id")?{designer_id:str("designer_id")}:{})};
 if(action==="deadline")return {deadline_at:val.iso(v["deadline_at"]),reason:str("reason")};
 if(action==="edit_dates")return {...("started_at" in v?{started_at:val.iso(v["started_at"])??null}:{}),...("completed_at" in v?{completed_at:val.iso(v["completed_at"])??null}:{})};
 if(action==="cancel")return {reason:str("reason")};
 if(action==="update")return Object.fromEntries(["ld_article","product_url","description","priority"]
  .filter(field=>field in v).map(field=>[field,str(field)]));
 return {};
}
