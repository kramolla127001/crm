import {useEffect,useRef,useState, type ReactNode} from "react";
import {ChevronRight} from "lucide-react";
import {StatusBadge} from "@/components/common";
import {fmtDateTime} from "@/lib/format";
import type {ActivityStage} from "@/lib/task-activity";
import {KANBAN_STATUS_ORDER} from "@/lib/kanban-visibility";
import {unifiedReviewStatus} from "@/lib/unified-review";
import type {Profile} from "@/lib/types";
import {scrollToTaskModalElement} from "@/lib/task-stage-scroll";

/**
 * Stage overview: only current material and stage-specific discussion.
 * Complete events, historical versions and audit details live in the bottom
 * History/Logs tabs. Receives only the latest visit for each status.
 */
export function TaskActivityFeed({stages,renderStageMedia,renderStageComments,renderCurrentNotice,renderStageTag,footer}:{
 stages:readonly ActivityStage[];
  profiles:ReadonlyMap<string,Profile>;
 renderStageMedia?:(stage:ActivityStage,index:number)=>ReactNode;
 renderStageComments?:(stage:ActivityStage,index:number)=>ReactNode;
 renderCurrentNotice?:((stage:ActivityStage)=>ReactNode)|undefined;
 renderStageTag?:((stage:ActivityStage,index:number)=>ReactNode)|undefined;
 footer?:ReactNode;
}) {
 const [overrides,setOverrides]=useState<Record<string,boolean>>({});
 const currentStageRef=useRef<HTMLDetailsElement|null>(null);
 const currentStatus=stages[0]?.status;
 useEffect(()=>{
  // Only on initial opening or when the active status changes. Keep the
  // parent task list and its scroll position untouched.
  if(!currentStatus||typeof window.requestAnimationFrame!=="function")return;
  const frame=window.requestAnimationFrame(()=>{
   scrollToTaskModalElement(currentStageRef.current);
  });
  return ()=>window.cancelAnimationFrame(frame);
 },[currentStatus]);
 // Keep the original newest-first indices: 0 is the active stage for media,
 // editing, even if it is not last in the Kanban order.
 // Sort only the rendered sections, using the board's single source of truth.
 const ordered=stages.map((stage,index)=>({stage,index}))
  .sort((a,b)=>KANBAN_STATUS_ORDER.indexOf(unifiedReviewStatus(a.stage.status))-KANBAN_STATUS_ORDER.indexOf(unifiedReviewStatus(b.stage.status)) || b.index-a.index);
 return <div className="space-y-3">
  {ordered.map(({stage,index})=>{
   const expanded=overrides[stage.id]??index===0;
   const media=renderStageMedia
    ?renderStageMedia(stage,index)
    :<p className="text-xs text-muted-foreground">Фотографии пока не добавлены.</p>;
   const notice=index===0?renderCurrentNotice?.(stage):null;
   return <details key={stage.id} id={index===0?"current-task-stage":undefined}
    ref={index===0?currentStageRef:undefined} open={expanded}
    className="group overflow-hidden rounded-xl border border-border/80 bg-card/70">
    <summary
     onClick={event=>{
      // Ignore native toggle events from React's initial open attribute;
      // only a user's summary click may override the default.
      event.preventDefault();
      setOverrides(prev=>({...prev,[stage.id]:!expanded}));
     }}
     className="flex cursor-pointer list-none items-center gap-3 px-4 py-3 hover:bg-accent/40 [&::-webkit-details-marker]:hidden">
     <ChevronRight className="size-4 shrink-0 text-muted-foreground transition-transform group-open:rotate-90" aria-hidden="true"/>
     <div className="inline-flex shrink-0 items-center">
      <StatusBadge status={stage.status}/>
      {renderStageTag?.(stage,index)}
     </div>
     <span className="min-w-0 flex-1 truncate text-xs text-muted-foreground">{fmtDateTime(stage.started_at)}</span>
    </summary>
    {(media!=null || notice!=null) &&
     <div className="border-t border-border/80 px-4 py-3">
      {media}
      {notice}
     </div>}
    {renderStageComments?.(stage,index)}
   </details>;
  })}
  {footer}
 </div>;
}
