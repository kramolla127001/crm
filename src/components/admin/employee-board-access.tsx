import {useCallback,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {LoadingState,ErrorState} from "@/components/common";
import {BoardPersonalAccess} from "@/components/boards/board-personal-access";
import {getEmployeeBoardAccess} from "@/lib/api/personal-permissions";

export function EmployeeBoardAccess({ownerId,userId,revision,disabled,onSaved,onBusy}:{ownerId:string;userId:string;revision:string;disabled:boolean;onSaved:()=>void|Promise<void>;onBusy:(busy:boolean)=>void}){
 const [offset,setOffset]=useState(0),[selected,setSelected]=useState<string|null>(null);
 const [nestedBusy,setNestedBusy]=useState(false);
 const reportBusy=useCallback((v:boolean)=>{setNestedBusy(v);onBusy(v);},[onBusy]);

 const key=["crm-employee-board-access",ownerId,userId,offset];
 const query=useQuery({queryKey:key,queryFn:()=>getEmployeeBoardAccess(userId,offset),retry:false,staleTime:0,gcTime:0,refetchOnMount:"always",refetchOnWindowFocus:false,refetchOnReconnect:false});
 const data=query.data;
 async function saved(){await onSaved();}
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const stale=data.configuration_revision!==revision;
 const locked=disabled||query.isFetching||stale;
 const listLocked=locked||nestedBusy;
 const current=data.items.find(b=>b.id===selected);
 return <section className="space-y-3 rounded-lg border bg-card p-4">
  <h3 className="font-semibold">Доступ к Canvas</h3>
  <p className="text-sm text-muted-foreground">Членство и фактическая видимость доски — разные состояния. Доступ к отдельным заявкам дополнительно зависит от версии процесса, этапа, области доступа и основной доски.</p>
  {!data.actor_active&&<p className="text-sm text-muted-foreground">Учётная запись или роль неактивна либо вход заблокирован. Настройка прав не активирует аккаунт.</p>}
  {stale&&<div className="flex flex-wrap items-center gap-2"><p role="alert" className="text-sm text-destructive">Настройки изменились. Обновите карточку.</p><Button variant="outline" disabled={disabled} onClick={onSaved}>Обновить</Button></div>}
  {!data.items.length&&<p className="text-sm text-muted-foreground">На этой странице нет досок.</p>}
  <div className="space-y-2">{data.items.map(b=><div key={b.id} className="flex flex-wrap items-center justify-between gap-3 rounded-md border bg-background p-3">
   <div className="min-w-40 flex-1"><p className="font-medium">{b.name}{b.active?"":" (неактивна)"}</p>
   <p className="text-xs text-muted-foreground">{b.member_id?(b.member_active?"Членство активно":"Членство отключено"):"Не назначен"} · {b.template_name?(b.template_name+(b.template_active?"":" (отключён)")):"Без шаблона"}</p>
   <p className="text-sm">{b.effective_visible?"Просмотр доски разрешён":"Просмотр доски запрещён"}</p></div>
   <Button variant="outline" disabled={listLocked} onClick={()=>setSelected(selected===b.id?null:b.id)}>{selected===b.id?"Закрыть":b.member_id?"Настроить":"Добавить"}</Button>
  </div>)}</div>
  {(offset>0||data.next_offset!==null)&&<div className="flex gap-2"><Button variant="outline" disabled={listLocked||offset===0} onClick={()=>{setSelected(null);setOffset(Math.max(0,offset-50));}}>Назад</Button><Button variant="outline" disabled={listLocked||data.next_offset===null} onClick={()=>{if(data.next_offset!==null){setSelected(null);setOffset(data.next_offset);}}}>Далее</Button></div>}
  {current&&<div className="space-y-2"><h4 className="font-medium">{current.name}</h4><BoardPersonalAccess key={current.id+":"+userId} boardId={current.id} userId={ownerId} employeeId={userId} disabled={locked} onBusy={reportBusy} onSaved={saved}/></div>}
 </section>;
}
