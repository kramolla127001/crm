import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {LoadingState,ErrorState} from "@/components/common";
import {getAdminScope,setAdminScope} from "@/lib/api/admin-delegation";

type Props={ownerId:string;userId:string;revision:string;disabled:boolean;onRefresh:()=>void;onSave:(fn:()=>Promise<unknown>,message:string)=>void};
export function EmployeeAdminScope({ownerId,userId,revision,disabled,onRefresh,onSave}:Props){
 const query=useQuery({queryKey:["crm-admin-scope",ownerId,userId,revision],queryFn:()=>getAdminScope(userId),retry:false,staleTime:0,refetchOnWindowFocus:false});
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const data=query.data,stale=data.configuration_revision!==revision,locked=disabled||query.isFetching||stale;
 return <section className="space-y-3 rounded-md border bg-background p-4">
  <h3 className="font-semibold">Область делегированного администрирования</h3>
  <p className="text-sm text-muted-foreground">Разрешение роли или персональное исключение определяет возможность редактировать ФИО. Здесь назначаются конкретные сотрудники. Ни одна из настроек отдельно не даёт доступ.</p>
  <p className="text-sm">Глобальное разрешение: {data.capability_effective?"действует":"не действует"}.</p>
  {!data.delegate_eligible&&<p className="text-sm text-muted-foreground">Сначала назначьте несистемную бизнес-роль. Ранее назначенные области можно отозвать.</p>}
  {stale&&<div className="flex items-center gap-2"><p role="alert" className="text-sm text-destructive">Настройки изменились.</p><Button variant="outline" disabled={disabled} onClick={onRefresh}>Обновить</Button></div>}
  {!data.targets.length&&<p className="text-sm text-muted-foreground">Нет допустимых сотрудников для назначения.</p>}
  {data.targets.map(t=><label key={t.id} className="flex items-center gap-3 rounded-md border p-3 text-sm">
   <input type="checkbox" checked={t.assigned} disabled={locked||(!t.assigned&&(!t.eligible||!data.delegate_eligible))}
    onChange={e=>{const allowed=e.target.checked;if(window.confirm(allowed?"Назначить этому сотруднику право изменять ФИО выбранной учётной записи при действующем глобальном разрешении?":"Отозвать область администрирования?"))onSave(()=>setAdminScope(userId,t.id,allowed,revision),"Область администрирования обновлена.");}}/>
   <span className="flex-1">{t.name}</span><span className="text-muted-foreground">{t.effective?"Доступ действует":t.assigned?"Назначено, не действует":"Не назначено"}</span>
  </label>)}
 </section>;
}
