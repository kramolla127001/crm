import {createFileRoute,Link} from "@tanstack/react-router";
import {useRef,useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {PageHeader,LoadingState,ErrorState} from "@/components/common";
import {useMe} from "@/hooks/use-auth";
import {getAdminSystemSettings,saveSystemSettings,settingsDraft,systemSettingsProblem,NAVIGATION_MODULES,formatSystemTime,type AdminSystemSettings,type SystemSettings,type NavigationModule} from "@/lib/api/system-settings";
import {getModuleAdmin,setAnalyticsEnabled,type ModuleAdmin} from "@/lib/api/canonical-analytics";
export const Route=createFileRoute("/_app/system-settings")({component:SystemSettingsPage});
export function SystemSettingsPage(){
 const me=useMe();
 return me.active&&me.role==="superuser"?<Workspace key={me.id} ownerId={me.id}/>:<p role="status">Системные настройки доступны владельцу.</p>;
}
function Workspace({ownerId}:{ownerId:string}){
 const client=useQueryClient();
 const key=["crm-system-settings-admin",ownerId];
 const query=useQuery({queryKey:key,queryFn:getAdminSystemSettings,retry:false,staleTime:0,refetchOnWindowFocus:false,refetchOnReconnect:false,gcTime:0});
 const [busy,setBusy]=useState(false),[reload,setReload]=useState(false),[error,setError]=useState(""),[notice,setNotice]=useState("");
 const running=useRef(false);
 async function save(s:SystemSettings,revision:string){
  if(running.current||reload)return;
  running.current=true;setBusy(true);setError("");setNotice("");
  try{
   const next=await saveSystemSettings(s,revision);
   await client.cancelQueries({queryKey:key});client.setQueryData(key,next);
   await client.invalidateQueries({queryKey:["crm-system-settings",ownerId]});
   await client.invalidateQueries({queryKey:["crm-module-admin",ownerId]});
   await client.invalidateQueries({queryKey:["crm-admin-audit",ownerId]});
   setNotice("Настройки сохранены.");
  }catch(e){setError(e instanceof Error?e.message:"Не удалось сохранить настройки.");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 async function refresh(){
  if(running.current)return;
  running.current=true;setBusy(true);setNotice("");setError("");
  try{const next=await getAdminSystemSettings();await client.cancelQueries({queryKey:key});client.setQueryData(key,next);setReload(false);}
  catch(e){setError(e instanceof Error?e.message:"Не удалось обновить настройки.");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 if(query.isError||!query.data)return query.isPending?<LoadingState/>:<ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 return <div className="space-y-4">
  <PageHeader title="Системные настройки"/>
  <Button asChild variant="outline"><Link to="/settings">К настройкам</Link></Button>
  {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
  {notice&&<p role="status">{notice}</p>}
  {reload&&<Button disabled={busy} variant="outline" onClick={()=>void refresh()}>Обновить перед повторным сохранением</Button>}
  <SettingsEditor key={query.data.configuration_revision+":"+JSON.stringify(query.data)} snapshot={query.data} disabled={busy||reload||query.isFetching} onSave={s=>void save(s,query.data!.configuration_revision)}/>
  <ModuleEditor ownerId={ownerId} disabled={busy||reload||query.isFetching} onChanged={()=>void refresh()}/>
 </div>;
}
function ModuleEditor({ownerId,disabled,onChanged}:{ownerId:string;disabled:boolean;onChanged:()=>void}){
 const client=useQueryClient();
 const key=["crm-module-admin",ownerId];
 const query=useQuery({queryKey:key,queryFn:getModuleAdmin,retry:false,staleTime:0,refetchOnWindowFocus:false,gcTime:0});
 const [busy,setBusy]=useState(false),[error,setError]=useState(""),[reload,setReload]=useState(false);
 const running=useRef(false);
 async function change(snapshot:ModuleAdmin){
  if(disabled||running.current||reload)return;
  running.current=true;setBusy(true);setError("");
  try{
   const next=await setAnalyticsEnabled(!snapshot.canonical_analytics,snapshot.configuration_revision);
   await client.cancelQueries({queryKey:key});client.setQueryData(key,next);
   await client.invalidateQueries({queryKey:["crm-module-availability",ownerId]});
   await client.invalidateQueries({queryKey:["crm-analytics-overview",ownerId]});
   await client.invalidateQueries({queryKey:["crm-analytics-flow",ownerId]});
   await client.invalidateQueries({queryKey:["crm-personal-reports",ownerId]});
   await client.invalidateQueries({queryKey:["crm-report-processes",ownerId]});
   await client.invalidateQueries({queryKey:["crm-report-run",ownerId]});
   await client.invalidateQueries({queryKey:["crm-report-drilldown",ownerId]});
   await client.invalidateQueries({queryKey:["crm-analytics-library",ownerId]});
   await client.invalidateQueries({queryKey:["crm-analytics-audience",ownerId]});
   await client.invalidateQueries({queryKey:["crm-analytics-library-run",ownerId]});
   await client.invalidateQueries({queryKey:["crm-admin-audit",ownerId]});
   onChanged();
  }catch(e){setError(e instanceof Error?e.message:"Не удалось изменить доступность.");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 async function refresh(){
  if(running.current)return;
  running.current=true;setBusy(true);setError("");
  try{const next=await getModuleAdmin();await client.cancelQueries({queryKey:key});client.setQueryData(key,next);setReload(false);}
  catch(e){setError(e instanceof Error?e.message:"Не удалось обновить настройки.");setReload(true);}
  finally{running.current=false;setBusy(false);}
 }
 return <section className="max-w-3xl space-y-3 rounded-lg border bg-card p-4">
  <h2 className="font-semibold">Серверная доступность модулей</h2>
  <p className="text-sm text-muted-foreground">Отключение новой аналитики блокирует её серверные запросы для всех пользователей. Права и данные сохраняются. Прежние модули пока управляются только через видимость меню.</p>
  {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
  {query.isError?<ErrorState error={query.error} onRetry={()=>query.refetch()}/>:!query.data?<LoadingState/>:<div className="flex flex-wrap items-center gap-3">
   <span>Универсальная аналитика: {query.data.canonical_analytics?"включена":"отключена"}</span>
   <Button variant="outline" type="button" disabled={disabled||busy||reload||query.isFetching} onClick={()=>void change(query.data!)}>{query.data.canonical_analytics?"Отключить":"Включить"}</Button>
  </div>}
  {reload&&<Button type="button" variant="outline" disabled={busy} onClick={()=>void refresh()}>Обновить доступность</Button>}
 </section>;
}
const labels:Record<NavigationModule,string>={legacy_tasks:"Прежние заявки",catalog:"Каталог товаров",storage:"Хранилище",analytics:"Прежняя аналитика"};
export function SettingsEditor({snapshot,disabled,onSave}:{snapshot:AdminSystemSettings;disabled:boolean;onSave:(s:SystemSettings)=>void}){
 const [draft,setDraft]=useState(()=>settingsDraft(snapshot));
 const problem=systemSettingsProblem(draft);
 const changed=JSON.stringify(draft)!==JSON.stringify(settingsDraft(snapshot));
 return <form className="max-w-3xl space-y-5 rounded-lg border bg-card p-4" onSubmit={e=>{e.preventDefault();if(!disabled&&changed&&!problem)onSave({...draft,app_name:draft.app_name.trim()});}}>
  <section className="space-y-3"><h2 className="font-semibold">Оформление и время</h2>
   <label className="block text-sm">Название приложения<Input className="mt-1" value={draft.app_name} maxLength={80} disabled={disabled} onChange={e=>setDraft(s=>({...s,app_name:e.target.value}))}/></label>
   <label className="block text-sm">Часовой пояс (IANA)<Input className="mt-1" list="crm-timezones" value={draft.timezone} maxLength={100} disabled={disabled} onChange={e=>setDraft(s=>({...s,timezone:e.target.value}))}/></label>
   <datalist id="crm-timezones">{["UTC","Europe/Moscow","Europe/Amsterdam","Europe/Berlin","Asia/Dubai","Asia/Almaty","America/New_York"].map(zone=><option key={zone} value={zone}/>)}</datalist>
   <p className="text-sm text-muted-foreground">Пример отображения: {formatSystemTime("2026-01-15T12:00:00Z",draft.timezone)}. Хранение дат не меняется.</p>
  </section>
  <fieldset disabled={disabled} className="space-y-2"><legend className="mb-2 font-semibold">Видимость пунктов меню</legend>
   <p className="text-sm text-muted-foreground">Скрытие ссылки не отключает серверный модуль и не отзывает разрешения. Универсальные заявки, доски и настройки остаются доступны по своим правилам.</p>
   {NAVIGATION_MODULES.map(key=><label key={key} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.navigation[key]} onChange={e=>setDraft(s=>({...s,navigation:{...s.navigation,[key]:e.target.checked}}))}/>{labels[key]}</label>)}
  </fieldset>
  {problem&&<p role="alert" className="text-sm text-destructive">{problem}</p>}
  <div className="flex gap-2"><Button type="submit" disabled={disabled||!changed||!!problem}>Сохранить настройки</Button><Button type="button" variant="outline" disabled={disabled||!changed} onClick={()=>setDraft(settingsDraft(snapshot))}>Сбросить изменения</Button></div>
 </form>;
}
