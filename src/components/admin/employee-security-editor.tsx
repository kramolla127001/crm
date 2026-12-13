import {useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {LoadingState,ErrorState} from "@/components/common";
import {PasswordGeneratorField} from "@/components/admin/password-generator-field";
import {getEmployeeSecurity,setEmployeeSecurity,type EmployeeSecuritySnapshot} from "@/lib/api/organization";
import {gateway} from "@/lib/local-client";

type Props={ownerId:string;userId:string;revision:string;disabled:boolean;onRefresh:()=>void;onSave:(fn:()=>Promise<unknown>,message:string)=>void};
export function EmployeeSecurityEditor(props:Props){
 const query=useQuery({queryKey:["crm-employee-security",props.ownerId,props.userId,props.revision],
 queryFn:()=>getEmployeeSecurity(props.userId),retry:false,staleTime:0,refetchOnWindowFocus:false,refetchOnReconnect:false});
 if(query.isPending)return <LoadingState/>;
 if(query.isError||!query.data)return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;
 if(query.data.configuration_revision!==props.revision)return <div className="space-y-2 rounded-md border p-3"><p>Настройки изменились. Обновите карточку.</p><Button variant="outline" disabled={props.disabled} onClick={props.onRefresh}>Обновить</Button></div>;
 return <SecurityForm key={query.dataUpdatedAt} snapshot={query.data} userId={props.userId} disabled={props.disabled||query.isFetching} onSave={props.onSave} onRefresh={props.onRefresh}/>;
}
function formatDate(value:string|null){if(!value)return "—";const date=new Date(value);return Number.isNaN(date.getTime())?"—":date.toLocaleString("ru-RU");}
function SecurityForm({snapshot,userId,disabled,onSave,onRefresh}:{snapshot:EmployeeSecuritySnapshot;userId:string;disabled:boolean;onSave:Props["onSave"];onRefresh:Props["onRefresh"]}){
 const s=snapshot.state,[password,setPassword]=useState("");
 const locked=snapshot.is_locked;
 function change(action:"lock"|"unlock"){
  if(disabled)return;
  if(!window.confirm(action==="lock"?"Бессрочно заблокировать вход сотрудника и отозвать его сессии?":"Снять блокировку входа? Статус активности и роль не изменятся."))return;
  onSave(()=>setEmployeeSecurity(userId,snapshot.configuration_revision,s,action),action==="lock"?"Вход заблокирован, сессии отозваны.":"Блокировка снята. Активность не изменена.");
 }
 return <section className="space-y-3 rounded-md border bg-background p-4">
  <h3 className="font-semibold">Безопасность учётной записи</h3>
  <div className="grid gap-2 text-sm sm:grid-cols-2">
   <div><p className="text-muted-foreground">Учётная запись</p><p>{s.active?"Активна":"Отключена"}</p></div>
   <div><p className="text-muted-foreground">Блокировка входа</p><p>{s.permanently_locked?(s.failed_logins>=6?"Бессрочная, лимит попыток исчерпан":"Бессрочная, административная"):(locked?"До "+formatDate(s.locked_until):"Нет")}</p></div>
   <div><p className="text-muted-foreground">Неудачных входов подряд</p><p>{s.failed_logins}</p></div>
   <div><p className="text-muted-foreground">Начало блокировки</p><p>{formatDate(s.lock_started_at)}</p></div>
   <div><p className="text-muted-foreground">Последняя смена пароля</p><p>{formatDate(s.password_changed_at)}</p></div>
  </div>
  <p className="text-sm text-muted-foreground">Блокировка входа не изменяет роль, активность и настроенные разрешения. Снятие блокировки не активирует отключённый аккаунт.</p>
  <div className="flex flex-wrap gap-2">
   {!s.permanently_locked&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>change("lock")}>Заблокировать вход</Button>}
   {locked&&<Button type="button" variant="outline" disabled={disabled} onClick={()=>change("unlock")}>Разблокировать вход</Button>}
   <Button type="button" variant="outline" disabled={disabled} onClick={onRefresh}>Обновить состояние</Button>
  </div>
  <form className="space-y-3 border-t pt-3" onSubmit={e=>{e.preventDefault();if(disabled||password.length<12||password.length>256)return;
   if(!window.confirm("Сбросить пароль сотрудника и отозвать его сессии? Блокировка и активность останутся без изменений."))return;
   const next=password;setPassword("");onSave(()=>gateway("reset_password",{user_id:userId,new_password:next}),"Пароль сброшен, сессии отозваны.");
  }}>
   <PasswordGeneratorField label="Новый пароль" placeholder="Не менее 12 символов" value={password} onChange={setPassword} disabled={disabled}/>
   <Button type="submit" variant="outline" disabled={disabled||password.length<12||password.length>256}>Сбросить пароль</Button>
  </form>
 </section>;
}
