import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useState } from "react";
import { RequestWipAudit } from "./request-wip-audit";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { LoadingState, ErrorState } from "@/components/common";
import { LocalApiError } from "@/lib/local-client";
import { listParticipants,listRequestHistory,eventLabel,type ParticipantPage } from "@/lib/api/requests";

type Props={accessRevision?:string|undefined;boardId?:string|null|undefined;canViewWipAudit?:boolean|undefined;canViewHistory?:boolean|undefined;canViewParticipants?:boolean|undefined;currentResponsibles?:string[]|undefined;requestId:string;userId:string;revision:string;disabled:boolean;onParticipant:(user:string,active:boolean,revision:string)=>void};
export function RequestActivity({accessRevision,boardId,canViewWipAudit,canViewHistory,canViewParticipants,currentResponsibles,requestId,userId,revision,disabled,onParticipant}:Props){
 const [tab,setTab]=useState<"participants"|"history"|"wip-audit"|null>(null);
 if(canViewHistory!==true&&canViewParticipants!==true&&canViewWipAudit!==true)return null;
 return <section className="space-y-3 border-t pt-4">
  <div className="flex flex-wrap gap-2">
   {canViewParticipants===true&&<Button type="button" disabled={disabled} variant={tab==="participants"?"default":"outline"} onClick={()=>setTab(tab==="participants"?null:"participants")}>Участники</Button>}
   {canViewHistory===true&&<Button type="button" disabled={disabled} variant={tab==="history"?"default":"outline"} onClick={()=>setTab(tab==="history"?null:"history")}>История</Button>}
   {canViewWipAudit===true&&<Button type="button" variant={tab==="wip-audit"?"default":"outline"} onClick={()=>setTab(tab==="wip-audit"?null:"wip-audit")}>Превышения WIP</Button>}
  </div>
  {canViewWipAudit===true&&tab==="wip-audit"&&<RequestWipAudit boardId={boardId} key={requestId+":"+revision} requestId={requestId} userId={userId} revision={revision}/>}
  {canViewParticipants===true&&tab==="participants"&&<Participants accessRevision={accessRevision} boardId={boardId} currentResponsibles={currentResponsibles} key={requestId+":"+revision} requestId={requestId} userId={userId} revision={revision} disabled={disabled} onParticipant={onParticipant}/>}
  {canViewHistory===true&&tab==="history"&&<History boardId={boardId} key={requestId+":"+revision} requestId={requestId} userId={userId} revision={revision}/>}
 </section>;
}
function AccessError({error,retry}:{error:unknown;retry:()=>void}){
 if(error instanceof LocalApiError&&error.status===403)return <p className="text-sm text-muted-foreground">Нет разрешения на этот раздел заявки.</p>;
 return <ErrorState error={error} onRetry={retry}/>;
}
function Participants({accessRevision,boardId,currentResponsibles,requestId,userId,revision,disabled,onParticipant}:Props){
 const [offset,setOffset]=useState(0);
 const query=useQuery({queryKey:["canonical-participants",userId,requestId,revision,accessRevision??null,offset,boardId??null],queryFn:()=>listParticipants(requestId,offset,boardId),...requestAccessRefresh});
 if(query.isError)return <AccessError error={query.error} retry={()=>void query.refetch()}/>;
 if(query.isPending||query.isFetching)return <LoadingState/>;
 const page:ParticipantPage=query.data;
 if(!query.isFetchedAfterMount)return <LoadingState/>;
 if(typeof accessRevision!=="string"||page.access_revision!==accessRevision||page.revision!==revision)return <p role="alert" className="text-sm">Разрешения или заявка изменились. Обновите карточку.</p>;
 return <div className="space-y-3">
  <h4 className="font-medium">Назначение участников</h4>
  <p className="text-sm text-muted-foreground">Назначение может предоставить доступ по области «Назначенные». Для добавления доступны только подходящие активные сотрудники.</p>
  {!page.items.length&&<p className="text-sm text-muted-foreground">Нет участников или доступных сотрудников.</p>}
  {page.items.map(p=><div key={p.id} className="flex items-center justify-between gap-2 rounded-md border p-2 text-sm">
   <span>{p.name}{p.assigned?" · Назначен":""}{currentResponsibles?.includes(p.id)?" · Ответственный за этап":""}</span>
   <Button size="sm" type="button" variant="outline" disabled={disabled||query.isFetching||!page.editable||page.revision!==revision||(!p.assigned&&!p.can_add)||currentResponsibles?.includes(p.id)}
    onClick={()=>{if(window.confirm(p.assigned?"Исключить участника? Его доступ по назначению может быть отозван.":"Назначить сотрудника? Это может предоставить доступ к заявке."))onParticipant(p.id,!p.assigned,page.revision);}}>{p.assigned?"Исключить":"Назначить"}</Button>
  </div>)}
  {page.revision!==revision&&<p className="text-sm text-muted-foreground">Карточка устарела. Обновите заявку.</p>}
  <div className="flex gap-2"><Button variant="outline" disabled={disabled||query.isFetching||offset===0} onClick={()=>setOffset(Math.max(0,offset-50))}>Назад</Button>
   <Button variant="outline" disabled={disabled||query.isFetching||page.next_offset===null} onClick={()=>{if(page.next_offset!==null)setOffset(page.next_offset);}}>Далее</Button></div>
 </div>;
}
function History({boardId,requestId,userId,revision}:{boardId?:string|null|undefined;requestId:string;userId:string;revision:string}){
 const [cursors,setCursors]=useState<(string|null)[]>([null]);
 const before=cursors[cursors.length-1]??null;
 const query=useQuery({queryKey:["canonical-history",userId,requestId,revision,before,boardId??null],queryFn:()=>listRequestHistory(requestId,before,boardId),...requestAccessRefresh});
 if(query.isError)return <AccessError error={query.error} retry={()=>void query.refetch()}/>;
 if(query.isPending||query.isFetching)return <LoadingState/>;
 const page=query.data;
 return <div className="space-y-3">
  <h4 className="font-medium">История изменений</h4>
  {!page.items.length&&<p className="text-sm text-muted-foreground">Нет событий.</p>}
  <ol className="space-y-2">{page.items.map(e=><li key={e.revision} className="rounded-md border p-3 text-sm">
   <p className="font-medium">{eventLabel(e.action)}</p>
   <p className="text-xs text-muted-foreground">{e.actor_name} · {new Date(e.created_at).toLocaleString("ru-RU")} · Версия {e.revision}</p>
  </li>)}</ol>
  <div className="flex gap-2"><Button variant="outline" disabled={query.isFetching||cursors.length===1} onClick={()=>setCursors(c=>c.slice(0,-1))}>Назад</Button>
   <Button variant="outline" disabled={query.isFetching||page.next_before===null} onClick={()=>{if(page.next_before)setCursors(c=>[...c,page.next_before]);}}>Далее</Button></div>
 </div>;
}
