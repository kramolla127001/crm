import {AlertTriangle,Zap} from "lucide-react";
import {isQuickFilterSelected,toggleQuickFilter,type TaskQuickSelection} from "@/lib/task-quick-filters";

/** Independent quick tags: selected tags have a straight 1px underline, slightly wider than the full pill. */
export function TaskQuickTags({
 value,myTurnCount,overdueCount,onChange,
}:{
 value:TaskQuickSelection|undefined;
 myTurnCount:number;
 overdueCount:number;
 onChange:(value:TaskQuickSelection|undefined)=>void;
}) {
 const myTurnSelected=isQuickFilterSelected(value,"myTurn");
 const overdueSelected=isQuickFilterSelected(value,"overdue");
 return <span className="inline-flex flex-wrap items-center gap-2 pb-1.5">
  <button type="button" aria-pressed={myTurnSelected}
   aria-label={`Ваш ход: ${myTurnCount} заявок. ${myTurnSelected?"Снять фильтр":"Показать все заявки, требующие вашего действия"}`}
   onClick={()=>onChange(toggleQuickFilter(value,"myTurn"))}
   className={`relative inline-flex min-h-7 items-center gap-1.5 rounded-full border border-primary/30 bg-primary/10 px-2.5 py-1 text-xs font-medium tabular-nums text-primary transition-colors hover:border-primary/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 ${myTurnSelected?"after:pointer-events-none after:absolute after:-bottom-[5px] after:-left-[3px] after:-right-[3px] after:h-px after:bg-primary":""}`}>
   <Zap className="size-3.5" aria-hidden="true"/> Ваш ход: {myTurnCount}
  </button>
  <button type="button" aria-pressed={overdueSelected}
   aria-label={`Просрочено: ${overdueCount} заявок. ${overdueSelected?"Снять фильтр":"Показать все доступные просроченные заявки"}`}
   onClick={()=>onChange(toggleQuickFilter(value,"overdue"))}
   className={`relative inline-flex min-h-7 items-center gap-1.5 rounded-full border border-tone-danger/30 bg-tone-danger/10 px-2.5 py-1 text-xs font-medium tabular-nums text-tone-danger transition-colors hover:border-tone-danger/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 ${overdueSelected?"after:pointer-events-none after:absolute after:-bottom-[5px] after:-left-[3px] after:-right-[3px] after:h-px after:bg-tone-danger":""}`}>
   <AlertTriangle className="size-3.5" aria-hidden="true"/> Просрочено: {overdueCount}
  </button>
 </span>;
}
