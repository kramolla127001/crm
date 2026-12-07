import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { ErrorState,LoadingState } from "@/components/common";
import { listParticipants } from "@/lib/api/requests";

type Props={userId:string;requestId:string;revision:string;current:string|null;currentName?:string|null|undefined;needsReview?:boolean|undefined;canOverride?:boolean|undefined;disabled:boolean;canAssign:boolean;onSave:(employee:string|null,reason:string|null)=>void};
export function StageResponsibility({userId,requestId,revision,current,currentName,needsReview,canOverride,disabled,canAssign,onSave}:Props){
 const [open,setOpen]=useState(false);
 const [offset,setOffset]=useState(0);
 const [selected,setSelected]=useState(current??"");
 const [override,setOverride]=useState(false);
 const [reason,setReason]=useState("");
 const query=useQuery({queryKey:["canonical-participants",userId,requestId,revision,offset],queryFn:()=>listParticipants(requestId,offset),enabled:open&&canAssign,retry:false,staleTime:0,gcTime:0});
 const page=query.data;
 const candidates=page?.items.filter(p=>p.assigned&&p.can_be_responsible!==false)??[];
 const locked=disabled||query.isFetching||query.isError||!page?.editable||page.revision!==revision;
 // No new participant is added by this panel. Eligibility remains server-side.
 const useOverride=canOverride!==false&&override;
 const valid=selected===""||candidates.some(p=>p.id===selected);
 return <section className="space-y-2 rounded-md border p-3" aria-label="Ответственный за этап">
  <h4 className="font-medium">Ответственный за этап</h4>
  <p className="text-sm">{current?(currentName||"Назначен ответственный"):"Без ответственного"}</p>
  {current&&needsReview===true&&<p role="status" className="text-sm font-medium text-destructive">Требуется переназначение ответственного.</p>}
  {canAssign&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>setOpen(!open)}>{open?"Закрыть назначение":"Изменить ответственного"}</Button>}
  {open&&canAssign&&(query.isError?<ErrorState error={query.error} onRetry={()=>query.refetch()}/>:query.isPending?<LoadingState/>:
   <form className="space-y-3" onSubmit={e=>{e.preventDefault();if(!locked&&valid&&selected!==(current??"")&&(!selected||!useOverride||reason.trim()))onSave(selected||null,selected&&useOverride?reason.trim():null);}}>
    <p className="text-xs text-muted-foreground">Выберите уже назначенного участника. Снятие ответственности не удаляет участника.</p>
    <label className="block text-sm">Ответственный сотрудник<select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected} disabled={locked} onChange={e=>setSelected(e.target.value)}>
     <option value="">Без ответственного</option>
     {selected&&!candidates.some(p=>p.id===selected)&&<option value={selected} disabled>Текущий выбор недоступен или вне страницы</option>}
     {candidates.map(p=><option key={p.id} value={p.id}>{p.name}{p.id===current?" (текущий)":""}</option>)}
    </select></label>
    <div className="flex gap-2"><Button type="button" variant="outline" disabled={disabled||query.isFetching||offset===0} onClick={()=>setOffset(Math.max(0,offset-50))}>Предыдущие участники</Button><Button type="button" variant="outline" disabled={disabled||query.isFetching||page?.next_offset==null} onClick={()=>{if(page?.next_offset!=null)setOffset(page.next_offset);}}>Следующие участники</Button></div>
    {selected&&canOverride!==false&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={override} disabled={locked} onChange={e=>setOverride(e.target.checked)}/>Запросить превышение WIP (требуется отдельное разрешение)</label>}
    {selected&&useOverride&&<label className="block text-sm">Причина превышения<textarea className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={1000} value={reason} disabled={locked} onChange={e=>setReason(e.target.value)}/></label>}
    {page?.revision!==revision&&<p role="alert" className="text-sm">Карточка устарела. Обновите заявку.</p>}
    <Button type="submit" disabled={locked||!valid||selected===(current??"")||!!selected&&useOverride&&!reason.trim()}>Сохранить ответственного</Button>
   </form>)}
 </section>;
}
