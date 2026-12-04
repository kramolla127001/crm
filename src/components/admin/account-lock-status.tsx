import { LockKeyhole } from "lucide-react";
import { Button } from "@/components/ui/button";

export interface AccountSecurityStatus {
 user_id:string;
 failed_logins:number;
 locked_until:string|null;
 permanently_locked:boolean;
 is_locked:boolean;
}

export function AccountLockStatus({
 status,canUnlock,canActivate=false,busy=false,onUnlock,
}:{
 status:AccountSecurityStatus|undefined;
 canUnlock:boolean;
 canActivate?:boolean;
 busy?:boolean;
 onUnlock:()=>void;
}) {
 // Show the security badge only when a real login block is in force.
 if(!status?.is_locked)return null;
 const until=status.locked_until?new Date(status.locked_until):null;
 const when=until&&!Number.isNaN(until.getTime())
  ?until.toLocaleString("ru-RU",{day:"numeric",month:"long",year:"numeric",hour:"2-digit",minute:"2-digit"})
  :null;
 const title=status.permanently_locked
  ?"Бессрочная блокировка — 6 неудачных входов"
  :`Вход заблокирован до ${when??"окончания срока"}`;
 return <div className="flex flex-wrap items-center gap-2 text-xs" aria-label="Безопасность входа">
  <span role="status" className="inline-flex items-center gap-1.5 rounded-md border border-destructive/40 bg-destructive/10 px-2 py-1 text-foreground">
   <LockKeyhole className="size-3.5" aria-hidden="true"/>
   {title} · Ошибок подряд: {status.failed_logins}/6
  </span>
  {canUnlock && <Button size="sm" variant="outline" type="button"
   onClick={onUnlock} disabled={busy} aria-label="Разблокировать учётную запись">
   {busy?"Разблокировка…":"Разблокировать"}
  </Button>}
  {canActivate && <span className="text-muted-foreground">
   Чтобы разблокировать, включите флажок «Активен»
  </span>}
  {!canActivate && !canUnlock && <span className="text-muted-foreground">
   Разблокировка — через суперпользователя или технического специалиста
  </span>}
 </div>;
}
