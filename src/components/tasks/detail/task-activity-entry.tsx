import type { ReactNode } from "react";
import { ArrowRight, Clock3, MessageSquareText } from "lucide-react";
import { StatusBadge } from "@/components/common";
import { CommentRoleBadge } from "@/components/tasks/detail/comment-role-badge";
import { fmtDateTime } from "@/lib/format";
import { activityDetails, activityStatusTransition, activityTitle } from "@/lib/task-activity";
import type { ActivityTimelineEntry } from "@/lib/task-activity";
import type { Profile } from "@/lib/types";

/** Only display a real name/handle: missing users must not create placeholder rows. */
function visiblePersonName(person: Profile | undefined): string | null {
 return person?.full_name?.trim() || person?.telegram?.trim() || person?.login?.trim() || null;
}

/** Reused by the History and Comments tabs. Keep optional fields out of the layout. */
export function TaskActivityEntry({
 item, profiles, roleNames, showStatus = false, media,
}: {
 item:ActivityTimelineEntry;
 profiles:ReadonlyMap<string,Profile>;
 roleNames?:ReadonlyMap<string,string> | undefined;
 showStatus?:boolean;
 media?:ReactNode;
}) {
 const transition=item.groupedUploads?null:activityStatusTransition(item);
 const names=item.groupedUploads
  ?[...new Set(item.groupedUploads
    .map(upload=>upload.actor_id?visiblePersonName(profiles.get(upload.actor_id)):null)
    .filter((name):name is string=>Boolean(name)))]
  :(item.actor_id?[visiblePersonName(profiles.get(item.actor_id))].filter((name):name is string=>Boolean(name)):[]);
 const actorLabel=item.groupedUploads
  ?names.length>1?"Загрузили":"Загрузил"
  :item.action==="created"||item.action==="create"?"Создатель"
   :["claim","claim_stylist","claim_design"].includes(item.action)?"Исполнитель":"Автор";
 const details=(item.groupedUploads
  ?[{label:"Фотографий",value:String(item.groupedUploads.length)}]
  :activityDetails(item).filter(detail=>!(transition&&detail.label==="Переход")))
  .filter(detail=>detail.value.trim().length>0&&detail.value.trim()!=="—")
  .map(detail=>{
   // Assignment events contain profile IDs, which should read as names.
   if(["Креатор","Стилист","Дизайнер"].includes(detail.label)){
    const name=visiblePersonName(profiles.get(detail.value));
    // A missing employee profile must never expose a raw identifier in History.
    return name?{...detail,value:name}:null;
   }
   return detail;
  })
  .filter((detail):detail is {label:string;value:string}=>detail!==null);
 const commentPerson=item.source==="comment"&&item.actor_id?profiles.get(item.actor_id):undefined;
 const formattedTime=fmtDateTime(item.created_at);
 return <article className="relative border-l border-border/80 py-3 pl-5 first:pt-2 last:pb-2">
  <span aria-hidden="true" className="absolute -left-[5px] top-5 size-2.5 rounded-full border-2 border-background bg-primary"/>
  <div className="flex flex-wrap items-start gap-x-3 gap-y-1">
   <span className="inline-flex min-w-0 flex-1 flex-wrap items-center gap-2 text-sm font-medium">
    {item.source==="comment"&&<MessageSquareText className="size-4 shrink-0 text-primary" aria-hidden="true"/>}
    {item.groupedUploads
     ?item.groupedUploads.length===1?"Загружена фотография":"Загружены фотографии"
     :item.action==="asset_version"&&item.details?.["mode"]==="reselect"
      ?"Выбрана предыдущая версия фотографии"
      :activityTitle(item.action)}
    {transition
     ?<span className="inline-flex flex-wrap items-center gap-1.5" aria-label="Переход статуса">
       <StatusBadge status={transition.from}/>
       <ArrowRight className="size-3.5 shrink-0 text-muted-foreground" aria-hidden="true"/>
       <StatusBadge status={transition.to}/>
      </span>
     :showStatus&&<StatusBadge status={item.status}/>}
   </span>
   {formattedTime!=="—"&&<time className="inline-flex shrink-0 items-center gap-1 text-xs text-muted-foreground" dateTime={item.created_at}>
    <Clock3 className="size-3" aria-hidden="true"/>{formattedTime}
   </time>}
  </div>
  {names.length>0&&<p className="mt-1 flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
   <span>{actorLabel}: <span className="font-medium text-foreground">{names.join(", ")}</span></span>
   {commentPerson&&<CommentRoleBadge person={commentPerson} roleNames={roleNames}/>}
  </p>}
  {details.length>0&&<dl className="mt-2 space-y-1.5 text-xs">
   {details.map((detail,i)=><div key={i} className="flex flex-wrap gap-x-2 gap-y-0.5">
    <dt className="shrink-0 text-muted-foreground">{detail.label}:</dt>
    <dd className="min-w-0 whitespace-pre-wrap break-words text-foreground">{detail.value}</dd>
   </div>)}
  </dl>}
  {media}
 </article>;
}
