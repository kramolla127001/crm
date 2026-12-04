import {describe,expect,it} from "vitest";
import {buildTaskActivity,activityDetails,activityTitle,flattenTaskHistory,groupStagePhotoUploads,reworkReasonForStage,cancellationReasonForStage} from "@/lib/task-activity";
import {normalizeTaskActivityIds} from "@/lib/api";
import type {TaskActivityRecord,TaskComment} from "@/lib/types";
const event=(id:string,time:string,action:string,before?:string,after?:string):TaskActivityRecord=>({
 id,task_id:"task",actor_id:"user",created_at:time,action,
 details:{before:{status:before},after:{status:after},payload:{}},
});
const comment=(id:string,time:string,body:string):TaskComment=>({
 id,task_id:"task",author_id:"staff",created_at:time,body,
});
describe("Task activity by historical status",()=>{
 it("normalizes PostgreSQL BIGINT event IDs and keeps the review → rework screen usable",()=>{
  // The real task_activity JSON endpoint returns task_events.id as a number.
  // Previously, equal event timestamps triggered id.localeCompare on that number.
  const fromServer=[
   {...event("1","2026-11-20T12:00:00Z","created"),id:101},
   {...event("2","2026-11-20T12:00:00Z","claim","to_do","in_progress"),id:102},
   {...event("3","2026-11-20T12:15:00Z","submit_ai","in_progress","review"),id:103},
   {...event("4","2026-11-20T12:20:00Z","reject_ai","review","rework"),id:104},
  ];
  fromServer[3]!.details!["payload"]={reason:"Исправить фон",slot_ids:["photo"]};
  const records=normalizeTaskActivityIds(fromServer);
  expect(records.map(item=>item.id)).toEqual(["101","102","103","104"]);
  const stages=buildTaskActivity(records,[],"rework","2026-11-20T12:00:00Z");
  expect(stages[0]?.status).toBe("rework");
  expect(stages[0]?.id).toBe("entered:104:rework");
  expect(reworkReasonForStage(stages[0]!,records)?.reason).toBe("Исправить фон");
  expect(flattenTaskHistory(stages).map(item=>item.entry.id))
   .toEqual(["101","102","103","104"]);
  // Also protect stage reconstruction when a legacy caller skips normalization.
  const direct=buildTaskActivity(fromServer as unknown as TaskActivityRecord[],[],"rework","2026-11-20T12:00:00Z");
  expect(direct[0]?.status).toBe("rework");
  expect(flattenTaskHistory(direct)).toHaveLength(4);
  expect(reworkReasonForStage(direct[0]!,fromServer as unknown as TaskActivityRecord[])?.reason)
   .toBe("Исправить фон");
 });

 it("sorts simultaneous BIGINT audit events numerically, including IDs above JS safe integer",()=>{
  const at="2026-11-20T12:00:00Z";
  const records=[event("10",at,"update"),event("9",at,"created")];
  const stages=buildTaskActivity(records,[],"to_do",at);
  expect(flattenTaskHistory(stages).map(({entry})=>entry.id)).toEqual(["9","10"]);

  const big=[event("9007199254740993",at,"update"),event("9007199254740992",at,"created")];
  const bigStages=buildTaskActivity(big,[],"to_do",at);
  expect(flattenTaskHistory(bigStages).map(({entry})=>entry.id))
   .toEqual(["9007199254740992","9007199254740993"]);
 });
 it("groups repeated visits to the same status as distinct lifecycle periods",()=>{
  const events=[
   event("1","2026-11-17T10:00:00Z","created"),
   event("2","2026-11-17T11:00:00Z","claim","to_do","in_progress"),
   event("3","2026-11-17T12:00:00Z","submit_ai","in_progress","review"),
   event("4","2026-11-17T13:00:00Z","reject_ai","review","rework"),
   event("5","2026-11-17T14:00:00Z","submit_ai","rework","review"),
  ];
  const stages=buildTaskActivity(events,[], "review","2026-11-17T09:00:00Z");
  expect(stages.map(x=>x.status)).toEqual(["review","rework","review","in_progress","to_do"]);
  expect(stages[0]?.entries).toHaveLength(0);
  expect(stages[1]?.entries.map(x=>x.id)).toEqual(["5"]);
 });
 it("shows stylist work as a real lifecycle group and a review conclusion as an event",()=>{
  const events=[
   event("1","2026-11-17T08:00:00Z","created"),
   event("2","2026-11-17T09:00:00Z","set_stylist","to_do","stylist"),
   event("3","2026-11-17T09:30:00Z","claim_stylist","stylist","stylist"),
   event("4","2026-11-17T10:00:00Z","finish_stylist","stylist","in_progress"),
   event("5","2026-11-17T11:00:00Z","submit_ai","in_progress","review"),
   event("6","2026-11-17T12:00:00Z","stylist_review","review","review"),
  ];
  events[5]!.details!["payload"]={comment:"Фотографии стилистически согласованы"};
  const stages=buildTaskActivity(events,[],"review","2026-11-17T08:00:00Z");
  expect(stages.map(stage=>stage.status)).toContain("stylist");
  expect(stages.find(stage=>stage.status==="stylist")?.started_at).toBe("2026-11-17T09:00:00Z");
  const conclusion=stages.find(stage=>stage.status==="review")?.entries.find(x=>x.action==="stylist_review");
  expect(conclusion).toBeDefined();
  expect(activityDetails(conclusion!)).toContainEqual({
   label:"Заключение",value:"Фотографии стилистически согласованы",
  });
 });
 it("shows stylist confirmation and the audited reason for bypassing it",()=>{
  const checked=event("checked","2026-11-18T11:30:00Z","stylist_review","review","review");
  checked.details!["payload"]={checked:true};
  const unchecked=event("unchecked","2026-11-18T11:40:00Z","stylist_review","review","review");
  unchecked.details!["payload"]={checked:false};
  const skipped=event("bypass","2026-11-18T12:00:00Z","stylist_bypass","review","review");
  skipped.details={
   reason:"Стилист недоступен",decision:"reject_ai",cycle:3,
  };
  const events=buildTaskActivity([checked,unchecked,skipped],[],"review","2026-11-18T10:00:00Z")
   .flatMap(stage=>stage.entries);
  expect(activityDetails(events.find(item=>item.id==="checked")!)).toContainEqual({
   label:"Утверждение всех AI-изображений",value:"Да",
  });
  expect(activityDetails(events.find(item=>item.id==="unchecked")!)).toContainEqual({
   label:"Утверждение всех AI-изображений",value:"Нет",
  });
  expect(activityDetails(events.find(item=>item.id==="bypass")!)).toContainEqual({
   label:"Причина отсутствия проверки стилистом",value:"Стилист недоступен",
  });
 });

 it("positions comments among events using the stage in effect at the comment time",()=>{
  const events=[
   event("1","2026-11-17T10:00:00Z","claim","to_do","in_progress"),
   event("2","2026-11-17T12:00:00Z","submit_ai","in_progress","review"),
  ];
  const stages=buildTaskActivity(events,[comment("c","2026-11-17T11:00:00Z","Готово")],"review","2026-11-17T08:00:00Z");
  expect(stages.find(x=>x.status==="in_progress")?.entries.map(x=>x.action)).toEqual(["comment","submit_ai"]);
 });
 it("produces an empty current stage when there is no history",()=>{
  const stages=buildTaskActivity([],[],"to_do","2026-11-17T10:00:00Z");
  expect(stages).toHaveLength(1);
  expect(stages[0]?.entries).toEqual([]);
 });
 it("keeps the reviewer role in AI rejection history without changing the actor",()=>{
  for(const [role,label] of [["stylist","Стилист"],["manager","Руководитель"]] as const){
   const entry=event("role", "2026-11-26T11:32:00Z", "reject_ai","review","rework");
   entry.details!["payload"]={slot_ids:["slot-a"],reason:"Исправить фон",reviewer_role:role};
   const details=activityDetails({
    id:entry.id,action:entry.action,actor_id:"superuser",created_at:entry.created_at,
    source:"event",status:"review",details:entry.details,
   });
   expect(details).toContainEqual({label:"Роль решения",value:label});
   expect(details).toContainEqual({label:"Фото",value:"1 фото"});
  }
 });

 it("describes transitions and fields without exposing unfiltered snapshots",()=>{
  const input=event("1","2026-11-17T10:00:00Z","reject_ai","review","rework");
  input.details!["payload"]={reason:"Не соответствует ТЗ",slot_ids:["a","b"]};
  const details=activityDetails({id:"1",action:"reject_ai",actor_id:"user",created_at:input.created_at,source:"event",status:"review",details:input.details});
  expect(details).toContainEqual({label:"Переход",value:"Проверка → Доработка"});
  expect(details).toContainEqual({label:"Фото",value:"2 фото"});
  expect(activityTitle("reject_ai")).toContain("доработку");
 });
});

describe("Cancellation reason in the Cancelled stage",()=>{
 const cancelled=(id:string,time:string,reason:string,action="cancel")=>{
  const record=event(id,time,action,"to_do","cancelled");
  record.details!["payload"]={reason};
  return record;
 };
 it("shows the saved reason from the transition which opened Cancelled",()=>{
  const original=cancelled("326","2026-11-26T13:12:40Z","  Ну вот так  ");
  const stages=buildTaskActivity([
   event("315","2026-11-26T13:08:24Z","created"),
   original,
  ],[],"cancelled","2026-11-26T13:08:24Z");
  expect(stages[0]?.status).toBe("cancelled");
  expect(stages[0]?.id).toBe("entered:326:cancelled");
  expect(cancellationReasonForStage(stages[0]!,[original])).toEqual({
   reason:"Ну вот так",actorId:"user",createdAt:"2026-11-26T13:12:40Z",
  });
 });
 it("also uses a manual status transition into Cancelled when it has a reason",()=>{
  const overridden=cancelled("override","2026-11-26T16:12:00Z","Заявка не нужна","change_status");
  const stages=buildTaskActivity([overridden],[],"cancelled","2026-11-26T16:00:00Z");
  expect(cancellationReasonForStage(stages[0]!,[overridden])?.reason).toBe("Заявка не нужна");
 });
 it("does not show a reason from an earlier cancellation, an unrelated action or a different stage",()=>{
  const previous=cancelled("previous","2026-11-25T12:00:00Z","Старая причина");
  const latest=cancelled("latest","2026-11-26T16:00:00Z","Текущая причина");
  const stage={id:"entered:latest:cancelled",status:"cancelled" as const};
  expect(cancellationReasonForStage(stage,[previous,latest])?.reason).toBe("Текущая причина");
  expect(cancellationReasonForStage(stage,[previous])).toBeNull();
  expect(cancellationReasonForStage({id:"entered:previous:ready",status:"ready"},[previous])).toBeNull();
  expect(cancellationReasonForStage({id:"current:cancelled",status:"cancelled"},[previous])).toBeNull();
  const incorrect=event("latest","2026-11-26T16:00:00Z","update","to_do","cancelled");
  incorrect.details!["payload"]={reason:"Не причина отмены"};
  expect(cancellationReasonForStage(stage,[incorrect])).toBeNull();
  const empty=cancelled("latest","2026-11-26T16:00:00Z","   ");
  expect(cancellationReasonForStage(stage,[empty])).toBeNull();
 });
});

describe("Grouped photo-upload timeline entries",()=>{
 const photo=(id:string,at:string,actor:string,slotId:string,version=1):TaskActivityRecord=>({
  id,task_id:"task",actor_id:actor,created_at:at,action:"asset_version",
  details:{slot_id:slotId,kind:"stylist_reference",version},
 });
 it("merges nonadjacent uploads within one stage and positions the group at the last actual photo time",()=>{
  const events=[
   event("1","2026-11-18T09:00:00Z","created"),
   event("2","2026-11-18T10:00:00Z","set_stylist","to_do","stylist"),
   photo("a","2026-11-18T10:10:00Z","staff-1","slot-a"),
   photo("b","2026-11-18T10:30:00Z","staff-1","slot-b"),
   event("3","2026-11-18T11:00:00Z","finish_stylist","stylist","in_progress"),
  ];
  const comments=[comment("between","2026-11-18T10:20:00Z","Проверено")];
  const stages=buildTaskActivity(events,comments,"in_progress","2026-11-18T08:00:00Z");
  const stylist=stages.find(stage=>stage.status==="stylist")!;
  const visible=groupStagePhotoUploads(stylist.entries,item=>
   item.id==="b"?"2026-11-18T10:35:00Z":item.created_at);
  const uploadEvents=visible.filter(item=>item.groupedUploads);
  expect(uploadEvents).toHaveLength(1);
  expect(uploadEvents[0]?.groupedUploads?.map(item=>item.id).sort()).toEqual(["a","b"]);
  expect(uploadEvents[0]?.created_at).toBe("2026-11-18T10:35:00Z");
  expect(uploadEvents[0]?.actor_id).toBe("staff-1");
  expect(visible.filter(item=>item.action==="comment")).toHaveLength(1);
  expect(visible.map(item=>item.action)).toEqual(["comment","photo_upload_group","finish_stylist"]);
 });
 it("displays all actions in chronological order while leaving status groups newest-first",()=>{
  const events=[
   event("1","2026-11-18T09:00:00Z","created"),
   event("2","2026-11-18T10:00:00Z","claim","to_do","in_progress"),
   event("3","2026-11-18T12:00:00Z","submit_ai","in_progress","review"),
  ];
  const comments=[
   comment("early","2026-11-18T10:30:00Z","Начинаю"),
   comment("late","2026-11-18T11:30:00Z","Завершаю"),
  ];
  const stages=buildTaskActivity(events,comments,"review","2026-11-18T08:00:00Z");
  expect(stages.map(stage=>stage.status)).toEqual(["review","in_progress","to_do"]);
  const entries=stages.find(stage=>stage.status==="in_progress")!.entries;
  expect(entries.map(item=>item.id)).toEqual(["early","late","3"]);
  expect(groupStagePhotoUploads(entries).map(item=>item.id)).toEqual(["early","late","3"]);
 });
 it("does not merge uploads from separate visits to the same status",()=>{
  const events=[
   event("1","2026-11-18T09:00:00Z","created"),
   event("2","2026-11-18T10:00:00Z","claim","to_do","in_progress"),
   photo("a","2026-11-18T10:10:00Z","staff-1","slot-a"),
   event("3","2026-11-18T11:00:00Z","submit_ai","in_progress","review"),
   event("4","2026-11-18T12:00:00Z","reject_ai","review","rework"),
   event("5","2026-11-18T13:00:00Z","change_status","rework","in_progress"),
   photo("b","2026-11-18T14:00:00Z","staff-1","slot-a",2),
  ];
  const groups=buildTaskActivity(events,[],"in_progress","2026-11-18T08:00:00Z")
   .filter(stage=>stage.status==="in_progress");
  expect(groups).toHaveLength(2);
  expect(groups.map(stage=>groupStagePhotoUploads(stage.entries)
   .find(item=>item.groupedUploads)?.groupedUploads?.map(photo=>photo.id))).toEqual([["b"],["a"]]);
 });
 it("does not credit a mixed-staff upload group to the last uploader",()=>{
  const uploads=[photo("a","2026-11-18T10:00:00Z","staff-1","slot-a"),
   photo("b","2026-11-18T10:30:00Z","staff-2","slot-b")];
  const groups=groupStagePhotoUploads(uploads.map(e=>({
   id:e.id,actor_id:e.actor_id,created_at:e.created_at,source:"event" as const,
   action:e.action,status:"stylist" as const,details:e.details,
  })));
  expect(groups).toHaveLength(1);
  expect(groups[0]?.actor_id).toBeNull();
  expect(groups[0]?.groupedUploads).toHaveLength(2);
 });
 it("does not count a reselected historical version as a new upload",()=>{
  const upload=photo("upload","2026-11-18T10:00:00Z","staff-1","slot-a");
  const reselect={...photo("reuse","2026-11-18T10:30:00Z","staff-1","slot-a"),
   details:{slot_id:"slot-a",kind:"stylist_reference",version:1,mode:"reselect"}};
  const visible=groupStagePhotoUploads([upload,reselect].map(item=>({
   id:item.id,actor_id:item.actor_id,action:item.action,
   created_at:item.created_at,source:"event" as const,status:"rework" as const,
   details:item.details,
  })));
  expect(visible).toHaveLength(2);
  expect(visible.find(item=>item.groupedUploads)?.groupedUploads?.map(item=>item.id)).toEqual(["upload"]);
  expect(visible.find(item=>item.id==="reuse")?.details?.["mode"]).toBe("reselect");
 });
 it("does not change stages without uploads",()=>{
  const input=[{id:"c",actor_id:null,action:"comment",created_at:"2026-11-18T11:00:00Z",
   status:"stylist" as const,source:"comment" as const,details:null}];
  expect(groupStagePhotoUploads(input)).toEqual(input);
 });
});


describe("Reviewer reason for the current AI rework",()=>{
 const reject=(id:string,time:string,reason:string)=>{
  const item=event(id,time,"reject_ai","review","rework");
  item.details!["payload"]={reason,slot_ids:["photo-1"]};
  return item;
 };
 it("takes the reviewer comment from the exact transition opening the current rework stage",()=>{
  const first=reject("reject-1","2026-11-18T11:00:00Z","Уберите лишний предмет");
  const second=reject("reject-2","2026-11-19T13:00:00Z","Исправьте цвет фона");
  const events=[
   event("claim","2026-11-18T09:00:00Z","claim","to_do","in_progress"),
   event("submit-1","2026-11-18T10:00:00Z","submit_ai","in_progress","review"),
   first,
   event("submit-2","2026-11-19T12:00:00Z","submit_ai","rework","review"),
   second,
  ];
  const stages=buildTaskActivity(events,[],"rework","2026-11-18T08:00:00Z");
  expect(stages[0]?.status).toBe("rework");
  expect(reworkReasonForStage(stages[0]!,events)).toEqual({
   reason:"Исправьте цвет фона",actorId:"user",createdAt:"2026-11-19T13:00:00Z",
  });
  expect(reworkReasonForStage(stages.find(stage=>stage.id==="entered:reject-1:rework")!,events)?.reason)
   .toBe("Уберите лишний предмет");
 });
 it("never shows a prior comment after a manual status override into rework",()=>{
  const previous=reject("old-rejection","2026-11-18T11:00:00Z","Предыдущее замечание");
  const events=[
   event("submit-1","2026-11-18T10:00:00Z","submit_ai","in_progress","review"),
   previous,
   event("submit-2","2026-11-18T12:00:00Z","submit_ai","rework","review"),
   event("override","2026-11-18T13:00:00Z","change_status","review","rework"),
  ];
  const stages=buildTaskActivity(events,[],"rework","2026-11-18T08:00:00Z");
  expect(reworkReasonForStage(stages[0]!,events)).toBeNull();
  expect(reworkReasonForStage(stages[1]!,events)).toBeNull();
 });
 it("does not invent feedback on a plain rework stage or when the reason is missing",()=>{
  const input=reject("reject","2026-11-19T12:00:00Z","  ");
  const stages=buildTaskActivity([input],[],"rework","2026-11-19T11:00:00Z");
  expect(reworkReasonForStage(stages[0]!,[input])).toBeNull();
  expect(reworkReasonForStage({id:"current:rework",status:"rework"},[input])).toBeNull();
  expect(reworkReasonForStage({id:"entered:reject:review",status:"review"},[input])).toBeNull();
 });
});

describe("Designer rework reasons",()=>{
 const reject=(id:string,time:string,reason:string)=>{
  const item=event(id,time,"reject_design","design_review","design_rework");
  item.details!["payload"]={reason,slot_ids:["design-photo"]};
  return item;
 };
 it("shows the reason, author and time from the latest design rejection",()=>{
  const first=reject("design-reject-1","2026-11-18T13:00:00Z","Исправить расположение текста");
  const second=reject("design-reject-2","2026-11-19T14:00:00Z","Изменить цвет кнопки");
  const events=[
   event("design-start","2026-11-18T10:00:00Z","claim_design","testing","design"),
   event("design-submit-1","2026-11-18T12:00:00Z","submit_design","design","design_review"),
   first,
   event("design-submit-2","2026-11-19T13:00:00Z","submit_design","design_rework","design_review"),
   second,
  ];
  const stages=buildTaskActivity(events,[],"design_rework","2026-11-18T09:00:00Z");
  expect(stages[0]?.id).toBe("entered:design-reject-2:design_rework");
  expect(reworkReasonForStage(stages[0]!,events)).toEqual({
   reason:"Изменить цвет кнопки",actorId:"user",createdAt:"2026-11-19T14:00:00Z",
  });
  const historical=stages.find(stage=>stage.id==="entered:design-reject-1:design_rework");
  expect(reworkReasonForStage(historical!,events)?.reason).toBe("Исправить расположение текста");
  // An earlier rejection must never replace the latest designer feedback.
  expect(reworkReasonForStage(stages[0]!,events)?.reason).not.toBe("Исправить расположение текста");
 });
 it("does not show an unrelated or stale reason after a manual design override",()=>{
  const prior=reject("old-design-reject","2026-11-18T11:00:00Z","Старое замечание");
  const events=[
   event("design-submit","2026-11-18T10:00:00Z","submit_design","design","design_review"),
   prior,
   event("design-resubmit","2026-11-18T12:00:00Z","submit_design","design_rework","design_review"),
   event("override","2026-11-18T13:00:00Z","change_status","design_review","design_rework"),
  ];
  const stages=buildTaskActivity(events,[],"design_rework","2026-11-18T09:00:00Z");
  expect(reworkReasonForStage(stages[0]!,events)).toBeNull();
  expect(reworkReasonForStage({id:"entered:old-design-reject:rework",status:"rework"},events)).toBeNull();
 });
 it("requires the exact design rejection, correct destination and nonempty reason",()=>{
  const wrongAction=event("x","2026-11-19T13:00:00Z","reject_ai","design_review","design_rework");
  wrongAction.details!["payload"]={reason:"Не относится к дизайну"};
  expect(reworkReasonForStage({id:"entered:x:design_rework",status:"design_rework"},[wrongAction])).toBeNull();
  const missing=reject("y","2026-11-19T13:00:00Z","  ");
  expect(reworkReasonForStage({id:"entered:y:design_rework",status:"design_rework"},[missing])).toBeNull();
  expect(reworkReasonForStage({id:"current:design_rework",status:"design_rework"},[missing])).toBeNull();
 });
 it("accepts numeric database event IDs just like creator rework",()=>{
  const record={...reject("design-3","2026-11-19T13:00:00Z","Переработать композицию"),id:456};
  const events=[record] as unknown as TaskActivityRecord[];
  const stages=buildTaskActivity(events,[],"design_rework","2026-11-19T12:00:00Z");
  expect(reworkReasonForStage(stages[0]!,events)?.reason).toBe("Переработать композицию");
 });
});
