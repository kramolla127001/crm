import {createFileRoute,Link} from "@tanstack/react-router";
import {useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {PageHeader,LoadingState,ErrorState} from "@/components/common";
import {useMe} from "@/hooks/use-auth";
import {isSystemOwner} from "@/lib/permissions";
import {useSystemSettings} from "@/hooks/use-system-settings";
import {formatSystemTime} from "@/lib/api/system-settings";
import {adminAuditLabel,listAdminAudit} from "@/lib/api/admin-audit";
export const Route=createFileRoute("/_app/admin-audit")({component:AdminAuditPage});
export function AdminAuditPage(){
 const me=useMe();
 return isSystemOwner(me)?<Workspace key={me.id} ownerId={me.id}/>:<p role="status">Журнал доступен системному владельцу.</p>;
}
function Workspace({ownerId}:{ownerId:string}){
 const {timezone}=useSystemSettings();
 const [cursors,setCursors]=useState<(string|null)[]>([null]);
 const cursor=cursors.at(-1)??null;
 const page=useQuery({queryKey:["crm-admin-audit",ownerId,cursor],queryFn:()=>listAdminAudit(cursor),retry:false,staleTime:0,gcTime:0});
 function refresh(){if(cursor===null)void page.refetch();else setCursors([null]);}
 return <div className="space-y-4">
  <PageHeader title="Журнал настроек"/>
  <div className="flex flex-wrap gap-2"><Button variant="outline" asChild><Link to="/settings">К настройкам</Link></Button><Button variant="outline" disabled={page.isFetching} onClick={refresh}>Обновить журнал</Button></div>
  <p className="text-sm text-muted-foreground">Журнал фиксирует изменения конфигурации. Отображаются время, ревизия, тип операции и безопасный идентификатор объекта. Содержимое прежних и новых настроек не передаётся. Часовой пояс: {timezone}.</p>
  {page.isError?<ErrorState error={page.error} onRetry={()=>page.refetch()}/>:page.isPending||page.isFetching?<LoadingState/>:page.data&&<>
    <p className="text-sm text-muted-foreground">Текущая ревизия настроек: {page.data.configuration_revision}</p>
    {!page.data.items.length?<p role="status">Нет записей на этой странице.</p>:<div className="overflow-x-auto rounded-md border">
      <table className="w-full text-sm"><thead className="bg-muted/40 text-left"><tr><th scope="col" className="p-3">Ревизия</th><th scope="col" className="p-3">Время</th><th scope="col" className="p-3">Операция</th><th scope="col" className="p-3">Объект</th></tr></thead>
       <tbody>{page.data.items.map(item=><tr key={item.revision} className="border-t"><td className="p-3 font-mono">{item.revision}</td><td className="whitespace-nowrap p-3"><time dateTime={item.created_at}>{formatSystemTime(item.created_at,timezone)}</time></td><td className="p-3">{adminAuditLabel(item.action)}</td><td className="break-all p-3 font-mono text-xs">{item.subject??"—"}</td></tr>)}</tbody>
      </table>
    </div>}
    <div className="flex flex-wrap gap-2"><Button variant="outline" disabled={cursors.length===1} onClick={()=>setCursors(old=>old.slice(0,-1))}>Предыдущая страница</Button><Button variant="outline" disabled={page.data.next_before_revision===null} onClick={()=>{const next=page.data?.next_before_revision;if(next)setCursors(old=>[...old,next]);}}>Следующая страница</Button></div>
  </>}
 </div>;
}
