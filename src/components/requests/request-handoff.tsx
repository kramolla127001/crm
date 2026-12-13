import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { ErrorState,LoadingState } from "@/components/common";
import { listHandoffCandidates,type RequestDetail } from "@/lib/api/requests";
import { ResponsiblePicker,type ResponsibleChoice } from "./responsible-picker";

type Props={boardId?:string|null|undefined;userId:string;value:RequestDetail;disabled:boolean;onHandoff:(stage:string,confirmed:boolean,employees:string[],reason:string|null)=>void};
export function RequestHandoff({boardId,userId,value,disabled,onHandoff}:Props){
 const [open,setOpen]=useState(false),[stage,setStage]=useState(""),[employees,setEmployees]=useState<ResponsibleChoice[]>([]),[offset,setOffset]=useState(0),[confirmed,setConfirmed]=useState(false),[override,setOverride]=useState(false),[reason,setReason]=useState("");
 const choice=value.transitions.find(t=>t.to_stage_id===stage);
 const canAssign=choice?.can_assign_responsible===true&&value.can_assign_responsible===true;
 const query=useQuery({queryKey:["canonical-handoff-candidates",userId,value.id,value.revision,value.access_revision??null,stage,offset,boardId??null],queryFn:()=>listHandoffCandidates(value.id,stage,offset,boardId),enabled:open&&canAssign&&!!choice&&choice.terminal!==true,...requestAccessRefresh});
 const consistent=typeof value.access_revision==="string"&&query.data?.access_revision===value.access_revision&&query.data.revision===value.revision;
 const page=consistent&&query.isFetchedAfterMount&&!query.isError?query.data:undefined,candidates=page?.items.filter(p=>p.assigned&&p.can_be_responsible===true)??[];
 const canOverride=choice?.can_override_wip===true;
 const useOverride=canOverride&&override;
 const next=choice?.terminal===true?[]:employees;
 const locked=disabled||(choice?.terminal!==true&&canAssign&&(query.isFetching||query.isError||!page?.editable||page.revision!==value.revision));
 const invalidSelected=next.some(p=>page?.items.some(c=>c.id===p.id&&c.can_be_responsible!==true));
 const valid=!locked&&(!override||canOverride)&&!!choice&&choice.can_handoff===true&&!choice.blocked_reason&&(!choice.wip_capacity_reached||useOverride)&&(!choice.require_confirmation||confirmed)&&(!choice.responsible_required||next.length>0)&&(!next.length||canAssign)&&!invalidSelected&&(!useOverride||!!reason.trim());
 if(value.terminal||!value.transitions.length)return null;
 return <section className="space-y-2 rounded-md border p-3" aria-label="Передача заявки">
  <Button type="button" variant="outline" disabled={disabled} onClick={()=>setOpen(!open)}>{open?"Закрыть передачу":"Передать на следующий этап"}</Button>
  {open&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(valid&&choice)onHandoff(choice.to_stage_id,choice.require_confirmation&&confirmed,next.map(p=>p.id),useOverride?reason.trim():null);}}>
   <p className="text-sm text-muted-foreground">Этап и список ответственных сохраняются одной операцией. Кандидаты проверяются по целевому этапу и выбранной доске. На завершающем этапе ответственность снимается.</p>
   <label className="block text-sm">Целевой этап<select className="mt-1 block w-full rounded-md border bg-background p-2" value={stage} disabled={disabled} onChange={e=>{setStage(e.target.value);setEmployees([]);setOffset(0);setConfirmed(false);setOverride(false);setReason("");}}>
    <option value="">Выберите этап</option>{value.transitions.map(t=><option key={t.to_stage_id} value={t.to_stage_id} disabled={!!t.blocked_reason||t.can_handoff!==true}>{t.name}</option>)}
   </select></label>
   {choice?.terminal===true&&<p className="text-sm text-muted-foreground">Завершающий этап: ответственность будет снята.</p>}
   {choice?.responsible_required&&<p className="text-sm">На этом этапе обязателен хотя бы один ответственный.{!canAssign?" У вас нет разрешения назначать сотрудников.":""}</p>}
   {choice&&choice.terminal!==true&&canAssign&&(query.isError?<ErrorState error={query.error} onRetry={()=>query.refetch()}/>:query.isPending||query.isFetching||!query.isFetchedAfterMount?<LoadingState/>:!consistent?<p role="alert" className="text-sm">Разрешения или заявка изменились. Обновите карточку.</p>:<>
    <ResponsiblePicker label="Ответственные на следующем этапе" selected={employees} candidates={candidates} disabled={locked} onChange={setEmployees}/>
    <div className="flex gap-2"><Button type="button" variant="outline" disabled={disabled||query.isFetching||offset===0} onClick={()=>setOffset(Math.max(0,offset-50))}>Предыдущие участники</Button><Button type="button" variant="outline" disabled={disabled||query.isFetching||page?.next_offset==null} onClick={()=>{if(page?.next_offset!=null)setOffset(page.next_offset);}}>Следующие участники</Button></div>
    {page?.revision!==value.revision&&<p role="alert">Карточка устарела. Обновите заявку.</p>}
   </>)}
   {choice?.require_confirmation&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={confirmed} disabled={disabled} onChange={e=>setConfirmed(e.target.checked)}/>Подтверждаю переход</label>}
   {choice?.wip_capacity_reached===true&&<p role="status" className="text-sm text-muted-foreground">Достигнут лимит WIP. {canOverride?"Укажите причину превышения.":"Переход сейчас недоступен."}</p>}
   {canOverride&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={override} disabled={disabled} onChange={e=>setOverride(e.target.checked)}/>Запросить превышение WIP</label>}
   {override&&!canOverride&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>{setOverride(false);setReason("");}}>Сбросить недоступное превышение WIP</Button>}
   {useOverride&&<label className="block text-sm">Причина превышения<textarea className="mt-1 block w-full rounded-md border bg-background p-2" value={reason} maxLength={1000} disabled={disabled} onChange={e=>setReason(e.target.value)}/></label>}
   <Button type="submit" disabled={!valid}>Подтвердить передачу</Button>
  </form>}
 </section>;
}
