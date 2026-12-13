import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { ErrorState,LoadingState } from "@/components/common";
import { LocalApiError } from "@/lib/local-client";
import { listRequestWipAudit } from "@/lib/api/wip";
import { eventLabel } from "@/lib/api/requests";

export function RequestWipAudit({boardId,userId,requestId,revision}:{boardId?:string|null|undefined;userId:string;requestId:string;revision:string}){
 const [cursors,setCursors]=useState<(string|null)[]>([null]);
 const before=cursors[cursors.length-1]??null;
 const query=useQuery({queryKey:["canonical-wip-audit",userId,requestId,revision,before,boardId??null],queryFn:()=>listRequestWipAudit(requestId,before,boardId),...requestAccessRefresh});
 // Do not display previously cached audit data during permission recheck.
 if(query.isError){
  if(query.error instanceof LocalApiError&&query.error.status===403)return <p role="status" className="text-sm text-muted-foreground">Нет разрешения на журнал превышений WIP.</p>;
  return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 }
 if(query.isPending||query.isFetching)return <LoadingState/>;
 const page=query.data;
 return <section className="space-y-3" aria-label="Журнал превышений WIP">
  <h4 className="font-medium">Журнал превышений WIP</h4>
  <p className="text-sm text-muted-foreground">Только подтверждённые превышения по этой заявке. Данные о скрытой нагрузке и других заявках не отображаются.</p>
  {!page.items.length&&<p className="text-sm text-muted-foreground">Превышений не зарегистрировано.</p>}
  <ol className="space-y-2">{page.items.map(e=><li key={e.revision} className="space-y-1 rounded-md border p-3 text-sm">
   <p className="font-medium">{eventLabel(e.action)}</p>
   <p className="text-xs text-muted-foreground">{e.actor_name} · {new Date(e.created_at).toLocaleString("ru-RU")} · Версия {e.revision}</p>
   <p className="whitespace-pre-wrap break-words"><span className="font-medium">Причина: </span>{e.reason}</p>
  </li>)}</ol>
  <div className="flex gap-2"><Button type="button" variant="outline" disabled={cursors.length===1} onClick={()=>setCursors(c=>c.slice(0,-1))}>Назад</Button>
   <Button type="button" variant="outline" disabled={page.next_before===null} onClick={()=>{if(page.next_before!==null)setCursors(c=>[...c,page.next_before]);}}>Далее</Button>
   <Button type="button" variant="outline" onClick={()=>void query.refetch()}>Обновить журнал</Button></div>
 </section>;
}
