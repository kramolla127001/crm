import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { ErrorState,LoadingState } from "@/components/common";
import { listParticipants,type StageResponsible } from "@/lib/api/requests";
import { ResponsiblePicker,type ResponsibleChoice } from "./responsible-picker";

type Props={accessRevision?:string|undefined;boardId?:string|null|undefined;userId:string;requestId:string;revision:string;current:StageResponsible[];required:boolean;canOverride?:boolean|undefined;disabled:boolean;canAssign:boolean;onSave:(employees:string[],reason:string|null)=>void};
export function StageResponsibility({accessRevision,boardId,userId,requestId,revision,current,required,canOverride,disabled,canAssign,onSave}:Props){
 const [open,setOpen]=useState(false),[offset,setOffset]=useState(0),[selected,setSelected]=useState<ResponsibleChoice[]>(current),[override,setOverride]=useState(false),[reason,setReason]=useState("");
 const query=useQuery({queryKey:["canonical-participants",userId,requestId,revision,accessRevision??null,offset,boardId??null],queryFn:()=>listParticipants(requestId,offset,boardId),enabled:open&&canAssign,...requestAccessRefresh});
 const consistent=typeof accessRevision==="string"&&query.data?.access_revision===accessRevision&&query.data.revision===revision;
 const page=consistent&&query.isFetchedAfterMount&&!query.isError?query.data:undefined;
 const candidates=page?.items.filter(p=>p.assigned&&p.can_be_responsible===true)??[];
 const locked=disabled||query.isFetching||query.isError||!page?.editable||page.revision!==revision;
 const changed=selected.length!==current.length||selected.some(p=>!current.some(c=>c.id===p.id));
 const invalidSelected=selected.some(p=>current.some(c=>c.id===p.id&&c.needs_review)||page?.items.some(c=>c.id===p.id&&c.can_be_responsible!==true));
 const useOverride=canOverride===true&&override&&selected.length>0;
 const valid=!locked&&(!override||canOverride===true)&&changed&&!invalidSelected&&(!required||selected.length>0)&&(!useOverride||!!reason.trim());
 return <section className="space-y-2 rounded-md border p-3" aria-label="Ответственные за этап">
  <h4 className="font-medium">Ответственные за этап</h4>
  <p className="text-xs text-muted-foreground">{required?"Назначение хотя бы одного сотрудника обязательно.":"Назначение необязательно."}</p>
  {!current.length&&<p className="text-sm">Без ответственных</p>}
  {current.map(p=><div key={p.id} className="text-sm">{p.name}{p.needs_review&&<p role="status" className="text-destructive">Проверьте назначение: сотрудник недоступен в текущем контексте.</p>}</div>)}
  {canAssign&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>setOpen(!open)}>{open?"Закрыть назначение":"Изменить ответственных"}</Button>}
  {open&&canAssign&&(query.isError?<ErrorState error={query.error} onRetry={()=>query.refetch()}/>:query.isPending||query.isFetching||!query.isFetchedAfterMount?<LoadingState/>:!consistent?<p role="alert" className="text-sm">Разрешения или заявка изменились. Обновите карточку.</p>:
   <form className="space-y-3" onSubmit={e=>{e.preventDefault();if(valid)onSave(selected.map(p=>p.id),useOverride?reason.trim():null);}}>
    <p className="text-xs text-muted-foreground">Выберите уже назначенных участников. Снятие ответственности не удаляет участника.</p>
    <ResponsiblePicker label="Ответственные сотрудники" selected={selected} candidates={candidates} disabled={locked} onChange={setSelected}/>
    <div className="flex gap-2"><Button type="button" variant="outline" disabled={disabled||query.isFetching||offset===0} onClick={()=>setOffset(Math.max(0,offset-50))}>Предыдущие участники</Button><Button type="button" variant="outline" disabled={disabled||query.isFetching||page?.next_offset==null} onClick={()=>{if(page?.next_offset!=null)setOffset(page.next_offset);}}>Следующие участники</Button></div>
    {selected.length>0&&canOverride===true&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={override} disabled={locked} onChange={e=>setOverride(e.target.checked)}/>Запросить превышение WIP</label>}
    {override&&canOverride!==true&&<Button type="button" variant="outline" disabled={locked} onClick={()=>{setOverride(false);setReason("");}}>Сбросить недоступное превышение WIP</Button>}
    {useOverride&&<label className="block text-sm">Причина превышения<textarea className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={1000} value={reason} disabled={locked} onChange={e=>setReason(e.target.value)}/></label>}
    {invalidSelected&&<p role="alert" className="text-sm">Уберите недоступных ответственных.</p>}
    {page?.revision!==revision&&<p role="alert" className="text-sm">Карточка устарела. Обновите заявку.</p>}
    <Button type="submit" disabled={!valid}>Сохранить ответственных</Button>
   </form>)}
 </section>;
}
