import {useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {LoadingState,ErrorState} from "@/components/common";
import {getEmployeeProfile,saveEmployeeProfile,type EmployeeProfileSnapshot,type EmployeeProfileValues} from "@/lib/api/organization";
import {isValidTelegramId} from "@/lib/staff-account";

type Props={ownerId:string;userId:string;revision:string;disabled:boolean;onRefresh:()=>void;onSave:(fn:()=>Promise<unknown>,message:string)=>void};
export function EmployeeProfileEditor(props:Props){
 const query=useQuery({queryKey:["crm-employee-profile",props.ownerId,props.userId,props.revision],
 queryFn:()=>getEmployeeProfile(props.userId),retry:false,staleTime:0,gcTime:0,refetchOnMount:"always",refetchOnWindowFocus:false,refetchOnReconnect:false});
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 if(query.data.configuration_revision!==props.revision)return <div className="space-y-2 rounded-md border p-3"><p>Настройки изменились. Обновите данные.</p><Button variant="outline" disabled={props.disabled} onClick={props.onRefresh}>Обновить</Button></div>;
 if(query.data.id!==props.userId||typeof query.data.synchronized!=="boolean"||!query.data.profile_mirror)return <p role="alert" className="text-sm text-destructive">Сервер вернул неполные данные профиля. Обновите карточку.</p>;
 return <ProfileForm key={JSON.stringify([query.data.values,query.data.profile_mirror,query.data.configuration_revision])} snapshot={query.data} disabled={props.disabled||query.isFetching} onSave={props.onSave}/>;
}
function ProfileForm({snapshot,disabled,onSave}:{snapshot:EmployeeProfileSnapshot;disabled:boolean;onSave:Props["onSave"]}){
 const old=snapshot.values;
 const [login,setLogin]=useState(old.login),[name,setName]=useState(old.name),[telegram,setTelegram]=useState(old.telegram),[telegramId,setTelegramId]=useState(old.telegram_id??"");
 const [scroll,setScroll]=useState<EmployeeProfileValues["scroll_mode"]>(old.scroll_mode);
 const values:EmployeeProfileValues={login:login.trim().toLowerCase(),name:name.trim(),telegram:telegram.trim(),telegram_id:telegramId.trim()||null,scroll_mode:scroll};
 const valid=/^[a-z][a-z0-9_.-]{2,39}$/.test(values.login)&&values.name.length>=2&&values.name.length<=160&&values.telegram.length<=100&&isValidTelegramId(telegramId);
 const changed=Object.keys(values).some(key=>values[key as keyof EmployeeProfileValues]!==old[key as keyof EmployeeProfileValues]);
 const repair=!snapshot.synchronized;
 return <form className="space-y-3 rounded-md border bg-background p-4" onSubmit={e=>{e.preventDefault();if(disabled||!valid||(!changed&&!repair))return;
  if(repair&&!window.confirm("Синхронизировать ФИО, Telegram и Telegram ID с указанными данными учётной записи?"))return;
  if((values.login!==old.login||values.telegram_id!==old.telegram_id)&&!snapshot.protected&&!window.confirm("Изменить идентификаторы сотрудника? Его текущие сессии будут отозваны."))return;
  onSave(()=>saveEmployeeProfile(snapshot.id,snapshot.configuration_revision,{values:old,profile_mirror:snapshot.profile_mirror},values),"Данные сотрудника сохранены.");
 }}>
  <h3 className="font-semibold">Данные учётной записи</h3>
  {repair&&<div role="alert" className="space-y-1 rounded-md border p-3 text-sm"><p className="font-medium">Данные учётной записи и профиля расходятся.</p><p className="text-muted-foreground">При сохранении указанные поля будут синхронизированы. Текущие значения профиля:</p><p>ФИО: {snapshot.profile_mirror.name}</p><p>Telegram: {snapshot.profile_mirror.telegram||"—"}</p><p>Telegram ID: {snapshot.profile_mirror.telegram_id??"—"}</p></div>}
  <div className="grid gap-3 sm:grid-cols-2">
   <label className="text-sm">Логин<Input className="mt-1" value={login} onChange={e=>setLogin(e.target.value)} maxLength={40} disabled={disabled||snapshot.protected}/></label>
   <label className="text-sm">ФИО<Input className="mt-1" value={name} onChange={e=>setName(e.target.value)} maxLength={160} disabled={disabled}/></label>
   <label className="text-sm">Telegram<Input className="mt-1" value={telegram} onChange={e=>setTelegram(e.target.value)} maxLength={100} disabled={disabled}/></label>
   <label className="text-sm">Telegram ID<Input className="mt-1" inputMode="numeric" value={telegramId} onChange={e=>setTelegramId(e.target.value)} maxLength={20} disabled={disabled}/></label>
   <label className="text-sm">Прокрутка Kanban<select className="mt-1 block w-full rounded-md border bg-background p-2" value={scroll} onChange={e=>setScroll(e.target.value==="page"?"page":"columns")} disabled={disabled}><option value="columns">По колонкам</option><option value="page">По странице</option></select></label>
  </div>
  {snapshot.protected&&<p className="text-sm text-muted-foreground">Логин системного владельца защищён. Остальные личные поля доступны для редактирования.</p>}
  {!valid&&<p className="text-sm text-destructive">Проверьте логин, ФИО и Telegram ID.</p>}
  <Button type="submit" disabled={disabled||!valid||(!changed&&!repair)}>{repair?"Синхронизировать профиль":"Сохранить данные"}</Button>
 </form>;
}
