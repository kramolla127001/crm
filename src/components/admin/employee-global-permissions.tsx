import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {ErrorState,LoadingState} from "@/components/common";
import {getGlobalOverrides,saveGlobalOverride} from "@/lib/api/personal-permissions";
export function EmployeeGlobalPermissions({ownerId,userId,revision,disabled,onSave,onRefresh}:{ownerId:string;userId:string;revision:string;disabled:boolean;onSave:(fn:()=>Promise<unknown>,message:string)=>void;onRefresh:()=>void}){
 const query=useQuery({queryKey:["crm-global-overrides",ownerId,userId],queryFn:()=>getGlobalOverrides(userId),retry:false,staleTime:0,gcTime:0,refetchOnMount:"always",refetchOnWindowFocus:false});
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 const data=query.data,stale=data.configuration_revision!==revision,locked=disabled||query.isFetching||stale;
 function save(permission:string,value:string){
  if(locked)return;
  onSave(()=>saveGlobalOverride(userId,permission,value==="inherit"?null:value==="allow",revision),"Персональное разрешение сохранено.");
 }
 return <section className="space-y-3 rounded-md border p-4"><h3 className="font-semibold">Персональные глобальные разрешения</h3>
  <p className="text-sm text-muted-foreground">Исключение переопределяет разрешение роли. «Наследовать» возвращает правило роли. Изменения сохраняются сразу. {!data.active&&"Учётная запись неактивна: доступ не предоставляется."}</p>
  <p className="text-xs text-muted-foreground">Создание, изменение и удаление товаров дополнительно требуют просмотра каталога. Управление хранилищем требует его просмотра. Публикация отчётов и дашбордов требует просмотра аналитики; данные ограничены доступом к заявкам на основной доске. Для делегированного администрирования также требуется назначенная область.</p>
  {stale&&<div className="flex flex-wrap items-center gap-2"><p role="alert" className="text-sm text-destructive">Настройки изменились. Обновите карточку.</p><Button variant="outline" disabled={disabled} onClick={onRefresh}>Обновить</Button></div>}
  {[...new Set(data.operations.map(o=>o.group))].map(group=><div key={group} className="space-y-2 border-t pt-3"><h4 className="text-sm font-semibold">{group}</h4>
   {data.operations.filter(o=>o.group===group).map(o=><div key={o.key} className="flex flex-wrap items-center justify-between gap-2"><div className="min-w-40 flex-1"><p className="text-sm">{o.label}</p><p className="text-xs text-muted-foreground">Роль: {o.inherited?"разрешено":"запрещено"} · Итог: {o.effective?"разрешено":"запрещено"}</p></div><select aria-label={o.label} className="rounded-md border bg-background p-2 text-sm" disabled={locked} value={o.override===null?"inherit":o.override?"allow":"deny"} onChange={e=>void save(o.key,e.target.value)}><option value="inherit">Наследовать</option><option value="allow">Разрешить</option><option value="deny">Запретить</option></select></div>)}
  </div>)}
 </section>;
}
