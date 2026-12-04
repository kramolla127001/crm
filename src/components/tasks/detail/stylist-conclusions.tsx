import { PersonChip } from "@/components/common";
import { fmtDateTime } from "@/lib/format";
import type { Profile,StylistConclusion } from "@/lib/types";

export function writtenStylistConclusions(items:readonly StylistConclusion[]):StylistConclusion[] {
 return items.filter(x=>x.comment?.trim().length>0).slice().sort((a,b)=>
  b.created_at.localeCompare(a.created_at)||b.id.localeCompare(a.id)
 );
}

export function StylistConclusionsPanel({items,profiles}:{
 items:readonly StylistConclusion[];
 profiles:ReadonlyMap<string,Profile>;
}) {
 const written=writtenStylistConclusions(items);
 return <section aria-label="Заключение стилиста" className="space-y-3 rounded-xl border bg-background/40 p-4">
  <h3 className="text-sm font-semibold">Заключение стилиста</h3>
  {!written.length?<p className="text-sm text-muted-foreground">Заключение не предоставлено.</p>
  :<div className="space-y-3">{written.map((item,index)=>{
   const author=item.actor_id?profiles.get(item.actor_id):undefined;
   return <article key={item.id} className="space-y-2 rounded-lg border bg-card p-3">
    <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground">
     {author?<PersonChip person={author}/>:<span>Автор не указан</span>}
     <time dateTime={item.created_at}>{fmtDateTime(item.created_at)}</time>
     {item.cycle&&<span>Цикл №{item.cycle}</span>}
     {index===0&&written.length>1&&<span className="font-medium text-foreground">Последнее заключение</span>}
    </div>
    <p className="whitespace-pre-wrap break-words text-sm">{item.comment.trim()}</p>
   </article>;
  })}</div>}
 </section>;
}
