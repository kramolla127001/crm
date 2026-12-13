import type {LoginFailureDetails} from "@/lib/local-client";

export interface LoginNotice {
 title:string;
 message:string;
 severity:"warning"|"danger";
 locked:boolean;
}
export function loginNotice(error:{message:string;code?:string;details?:LoginFailureDetails}):LoginNotice {
 const code=error.code;
 if(code==="LOGIN_RATE_LIMITED"){
  const seconds=error.details?.retry_after;
  const wait=typeof seconds==="number"&&Number.isFinite(seconds)&&seconds>0
   ?` Повторите попытку приблизительно через ${Math.ceil(seconds/60)} мин.`
   :" Попробуйте позже.";
  return {title:"Слишком много попыток входа",
   message:"Сработало ограничение частоты запросов."+wait+
    " Учётная запись из-за этого не блокируется.",
   severity:"warning",locked:false};
 }
 if(code==="ACCOUNT_LOCKED_PERMANENT") return {
  title:"Учётная запись заблокирована бессрочно",
  message:(typeof error.details?.failed_logins==="number"&&error.details.failed_logins<6?"Вход заблокирован администратором. ":"Превышен лимит: 6 неудачных попыток входа. ")+"Самостоятельно восстановить доступ нельзя. Обратитесь к суперпользователю.",
  severity:"danger",locked:true,
 };
 if(code==="ACCOUNT_LOCKED_TEMP"){
  const until=error.details?.locked_until;
  const date=until?new Date(until):null;
  const formatted=date&&!Number.isNaN(date.getTime())
   ?date.toLocaleString("ru-RU",{day:"numeric",month:"long",year:"numeric",hour:"2-digit",minute:"2-digit"})
   :null;
  return {
   title:"Вход временно заблокирован",
   message:`После ${error.details?.failed_logins===5?"5":"4"} неудачных попыток учётная запись временно отключена.`+
    (formatted?` Повторите вход после ${formatted}.`:" Повторите вход после окончания блокировки.")+
    " Если требуется досрочная разблокировка, обратитесь к суперпользователю или техническому специалисту.",
   severity:"danger",locked:true,
  };
 }
 if(code==="INVALID_CREDENTIALS"&&typeof error.details?.remaining_attempts==="number")return {
  title:"Неверный логин или пароль",
  message:`До блокировки на 1 час осталось ${error.details.remaining_attempts} ${attemptWord(error.details.remaining_attempts)}.`,
  severity:"warning",locked:false,
 };
 return {title:"Не удалось войти",message:error.message,severity:"warning",locked:false};
}
function attemptWord(n:number){
 if(n===1)return "попытка";
 if(n>=2&&n<=4)return "попытки";
 return "попыток";
}
