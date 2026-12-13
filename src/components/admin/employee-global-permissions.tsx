import {useRef,useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {ErrorState,LoadingState} from "@/components/common";
import {getGlobalOverrides,saveGlobalOverride} from "@/lib/api/personal-permissions";
export function EmployeeGlobalPermissions({ownerId,userId,disabled,onSaved}:{ownerId:string;userId:string;disabled:boolean;onSaved:()=>void}){
 const client=useQueryClient(),key=["crm-global-overrides",ownerId,userId];
 const query=useQuery({queryKey:key,queryFn:()=>getGlobalOverrides(userId),retry:false,staleTime:0,refetchOnWindowFocus:false});
 const [busy,setBusy]=useState(false),[error,setError]=useState(""),[reload,setReload]=useState(false);
 const running=useRef(false);
 async function save(permission:string,value:string){
  if(running.current||disabled||reload||!query.data)return;
  running.current=true;setBusy(true);setError("");
  try{await saveGlobalOverride(userId,permission,value==="inherit"?null:value==="allow",query.data.configuration_revision);await client.cancelQueries({queryKey:key});client.setQueryData(key,await getGlobalOverrides(userId));onSaved();}
  catch(e){setError(e instanceof Error?e.message:"Не удалось сохранить разрешение.");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const data=query.data,locked=disabled||busy||reload||query.isFetching;
 return <section className="space-y-3 rounded-md border p-4"><h3 className="font-semibold">Персональные глобальные разрешения</h3>
  <p className="text-sm text-muted-foreground">Исключение переопределяет разрешение роли. «Наследовать» возвращает правило роли. Изменения сохраняются сразу. {!data.active&&"Учётная запись неактивна: доступ не предоставляется."}</p>
  <p className="text-xs text-muted-foreground">Создание, изменение и удаление товаров дополнительно требуют просмотра каталога. Управление хранилищем требует его просмотра. Публикация отчётов и дашбордов требует просмотра аналитики; данные ограничены доступом к заявкам на основной доске. Для делегированного администрирования также требуется назначенная область.</p>
  {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
  {reload&&<Button variant="outline" disabled={busy||query.isFetching} onClick={async()=>{const result=await query.refetch();if(result.isSuccess){setReload(false);setError("");}}}>Обновить разрешения</Button>}
  {[...new Set(data.operations.map(o=>o.group))].map(group=><div key={group} className="space-y-2 border-t pt-3"><h4 className="text-sm font-semibold">{group}</h4>
   {data.operations.filter(o=>o.group===group).map(o=><div key={o.key} className="flex flex-wrap items-center justify-between gap-2"><div className="min-w-40 flex-1"><p className="text-sm">{o.label}</p><p className="text-xs text-muted-foreground">Роль: {o.inherited?"разрешено":"запрещено"} · Итог: {o.effective?"разрешено":"запрещено"}</p></div><select aria-label={o.label} className="rounded-md border bg-background p-2 text-sm" disabled={locked} value={o.override===null?"inherit":o.override?"allow":"deny"} onChange={e=>void save(o.key,e.target.value)}><option value="inherit">Наследовать</option><option value="allow">Разрешить</option><option value="deny">Запретить</option></select></div>)}
  </div>)}
 </section>;
}
