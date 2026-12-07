import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { ErrorState,LoadingState } from "@/components/common";
import { listParticipants,type RequestDetail } from "@/lib/api/requests";

type Props={userId:string;value:RequestDetail;disabled:boolean;onHandoff:(stage:string,confirmed:boolean,employee:string|null,reason:string|null)=>void};
export function RequestHandoff({userId,value,disabled,onHandoff}:Props){
 const [open,setOpen]=useState(false);
 const [stage,setStage]=useState("");
 const [employee,setEmployee]=useState("");
 const [offset,setOffset]=useState(0);
 const [confirmed,setConfirmed]=useState(false);
 const [override,setOverride]=useState(false);
 const [reason,setReason]=useState("");
 const query=useQuery({queryKey:["canonical-participants",userId,value.id,value.revision,offset],queryFn:()=>listParticipants(value.id,offset),enabled:open&&value.can_assign_responsible===true,retry:false,staleTime:0,gcTime:0});
 const page=query.data;
 const candidates=page?.items.filter(p=>p.assigned&&p.can_be_responsible!==false)??[];
 const choice=value.transitions.find(t=>t.to_stage_id===stage);
 const useOverride=value.can_override_wip!==false&&override;
 const nextEmployee=choice?.terminal===true?"":employee;
 const locked=disabled||(choice?.terminal!==true&&value.can_assign_responsible===true&&(query.isFetching||query.isError||!page?.editable||page.revision!==value.revision));
 const valid=!locked&&!!choice&&!choice.blocked_reason&&(!choice.require_confirmation||confirmed)&&(!nextEmployee||candidates.some(p=>p.id===nextEmployee))&&(!useOverride||!!reason.trim());
 if(value.terminal||!value.transitions.length)return null;
 return <section className="space-y-2 rounded-md border p-3" aria-label="Передача заявки">
  <Button type="button" variant="outline" disabled={disabled} onClick={()=>setOpen(!open)}>{open?"Закрыть передачу":"Передать на следующий этап"}</Button>
  {open&&<form className="space-y-3" onSubmit={e=>{e.preventDefault();if(valid&&choice)onHandoff(choice.to_stage_id,choice.require_confirmation&&confirmed,nextEmployee||null,useOverride?reason.trim():null);}}>
   <p className="text-sm text-muted-foreground">Этап и ответственный сохраняются одной операцией. Без нового ответственного прежняя ответственность снимается. На завершающем этапе ответственный не допускается.</p>
   <label className="block text-sm">Целевой этап<select className="mt-1 block w-full rounded-md border bg-background p-2" value={stage} disabled={disabled} onChange={e=>{setStage(e.target.value);setEmployee("");setConfirmed(false);}}>
    <option value="">Выберите этап</option>{value.transitions.map(t=><option key={t.to_stage_id} value={t.to_stage_id} disabled={!!t.blocked_reason}>{t.name}</option>)}
   </select></label>
   {choice?.terminal===true&&<p className="text-sm text-muted-foreground">Завершающий этап: ответственность будет снята.</p>}
   {choice?.terminal!==true&&value.can_assign_responsible===true&&(query.isError?<ErrorState error={query.error} onRetry={()=>query.refetch()}/>:query.isPending?<LoadingState/>:<>
    <label className="block text-sm">Следующий ответственный<select className="mt-1 block w-full rounded-md border bg-background p-2" value={employee} disabled={locked} onChange={e=>setEmployee(e.target.value)}>
     <option value="">Без ответственного</option>
     {employee&&!candidates.some(p=>p.id===employee)&&<option value={employee} disabled>Выбор недоступен или вне страницы</option>}
     {candidates.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}
    </select></label>
    <div className="flex gap-2"><Button type="button" variant="outline" disabled={disabled||query.isFetching||offset===0} onClick={()=>setOffset(Math.max(0,offset-50))}>Предыдущие участники</Button><Button type="button" variant="outline" disabled={disabled||query.isFetching||page?.next_offset==null} onClick={()=>{if(page?.next_offset!=null)setOffset(page.next_offset);}}>Следующие участники</Button></div>
    {page?.revision!==value.revision&&<p role="alert">Карточка устарела. Обновите заявку.</p>}
   </>)}
   {choice?.require_confirmation&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={confirmed} disabled={disabled} onChange={e=>setConfirmed(e.target.checked)}/>Подтверждаю переход</label>}
   {value.can_override_wip!==false&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={override} disabled={disabled} onChange={e=>setOverride(e.target.checked)}/>Запросить превышение WIP (требуется отдельное разрешение)</label>}
   {useOverride&&<label className="block text-sm">Причина превышения<textarea className="mt-1 block w-full rounded-md border bg-background p-2" value={reason} maxLength={1000} disabled={disabled} onChange={e=>setReason(e.target.value)}/></label>}
   <Button type="submit" disabled={!valid}>Подтвердить передачу</Button>
  </form>}
 </section>;
}
