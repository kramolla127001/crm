import {useRef,useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {LoadingState,ErrorState,PageHeader} from "@/components/common";
import {requestAccessRefresh} from "@/lib/request-access-refresh";
import {getScopedEmployees,setScopedEmployeeName,type ScopedEmployee} from "@/lib/api/admin-delegation";
export function DelegatedEmployees({userId}:{userId:string}){
 const client=useQueryClient(),key=["crm-admin-scoped-employees",userId];
 const query=useQuery({queryKey:key,queryFn:getScopedEmployees,...requestAccessRefresh});
 const [selected,setSelected]=useState(""),[busy,setBusy]=useState(false),[error,setError]=useState(""),[notice,setNotice]=useState(""),[reload,setReload]=useState(false);
 const running=useRef(false);
 async function save(target:ScopedEmployee,name:string,revision:string){
  if(running.current||reload)return;running.current=true;setBusy(true);setError("");setNotice("");
  let committed=false;
  try{await setScopedEmployeeName(target.id,target.name,name,revision);committed=true;await client.cancelQueries({queryKey:key});client.setQueryData(key,await getScopedEmployees());void client.invalidateQueries({queryKey:["profiles"]});setNotice("ФИО сохранено.");}
  catch(e){setReload(true);setError((committed?"ФИО сохранено, но список не обновлён. ":"")+(e instanceof Error?e.message:"Не удалось сохранить ФИО."));}
  finally{running.current=false;setBusy(false);}
 }
 async function refresh(){if(running.current)return;const result=await query.refetch();if(result.isSuccess){setReload(false);setError("");}}
 if(query.isPending||!query.isFetchedAfterMount)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={refresh}/>;
 const data=query.data,target=data.items.find(t=>t.id===selected),disabled=busy||query.isFetching||reload;
 return <div className="space-y-4"><PageHeader title="Сотрудники"/>
  <p className="text-sm text-muted-foreground">Доступно только редактирование ФИО сотрудников в назначенной области. Роли, логины, пароли, блокировки и другие права недоступны.</p>
  {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
  {notice&&<p role="status" className="text-sm">{notice}</p>}
  <section className="space-y-3 rounded-lg border bg-card p-4">
   {!data.items.length&&<p className="text-sm text-muted-foreground">Нет сотрудников в действующей области доступа.</p>}
   <label className="block text-sm">Сотрудник<select className="mt-1 block w-full rounded-md border bg-background p-2" value={target?.id??""} disabled={disabled} onChange={e=>{setSelected(e.target.value);setError("");setNotice("");}}><option value="">Выберите сотрудника</option>{data.items.map(t=><option key={t.id} value={t.id}>{t.name}</option>)}</select></label>
   {target&&<NameForm key={JSON.stringify([target.id,data.configuration_revision,target.name,target.synchronized])} target={target} disabled={disabled} onSave={name=>void save(target,name,data.configuration_revision)}/>}
   <Button variant="outline" disabled={busy||query.isFetching} onClick={()=>void refresh()}>Обновить список</Button>
  </section>
 </div>;
}
function NameForm({target,disabled,onSave}:{target:ScopedEmployee;disabled:boolean;onSave:(name:string)=>void}){
 const [name,setName]=useState(target.name),value=name.trim(),valid=value.length>=2&&value.length<=160;
 return <form className="space-y-3" onSubmit={e=>{e.preventDefault();if(!disabled&&target.synchronized&&valid&&value!==target.name)onSave(value);}}>
  {!target.synchronized&&<p role="alert" className="text-sm text-destructive">Данные профиля расходятся. Обратитесь к владельцу для синхронизации.</p>}
  <label className="block text-sm">ФИО<Input className="mt-1" value={name} onChange={e=>setName(e.target.value)} maxLength={160} disabled={disabled||!target.synchronized}/></label>
  <Button type="submit" disabled={disabled||!target.synchronized||!valid||value===target.name}>Сохранить ФИО</Button>
 </form>;
}
