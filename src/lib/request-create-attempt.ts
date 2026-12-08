import type { CreateOption } from "@/lib/api/requests";

type Attempt={operation_id:string;fingerprint:string};
type AttemptStorage=Pick<Storage,"getItem"|"setItem"|"removeItem">;
const storageKey=(userId:string)=>"crm:request-create:pending:v1:"+userId;
const uuidPattern=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function readCreateAttempt(storage:AttemptStorage,userId:string):Attempt|null {
 const raw=storage.getItem(storageKey(userId));
 if(raw===null)return null;
 const parsed:unknown=JSON.parse(raw);
 if(!parsed||typeof parsed!=="object"||!("operation_id" in parsed)||!("fingerprint" in parsed)||
 typeof parsed.operation_id!=="string"||!uuidPattern.test(parsed.operation_id)||
 typeof parsed.fingerprint!=="string"||!parsed.fingerprint)
 throw new Error("Не удалось прочитать предыдущую отправку. Проверьте список заявок и сбросьте незавершённую операцию.");
 return {operation_id:parsed.operation_id,fingerprint:parsed.fingerprint};
}
async function digest(payload:string):Promise<string>{
 const bytes=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(payload));
 return Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,"0")).join("");
}
// Store only an opaque UUID and a digest, never the description or title.
// Same tab/user + same normalized fields must reuse the pending operation.
// A different payload requires an explicit acknowledgement of uncertain outcome.
export async function prepareCreateAttempt(storage:AttemptStorage,userId:string,option:CreateOption,title:string,description:string,
 fingerprintOf:(payload:string)=>Promise<string>=digest,newId:()=>string=()=>crypto.randomUUID(),wipReason:string|null=null,employees:string[]=[],initial?:{version_id:string;values:Record<string,string|boolean>}):Promise<string>{
 const payload:unknown[]=[option.process_id,option.department_id,option.team_id,title.trim(),description];
 if(wipReason!==null){const reason=wipReason.trim();if(!reason||reason.length>1000)throw new Error("Укажите причину превышения WIP.");payload.push("wip_override",reason);}
 const ids=[...employees].map(id=>id.toLowerCase()).sort();
 if(ids.length>100||new Set(ids).size!==ids.length||ids.some(id=>!uuidPattern.test(id)))throw new Error("Некорректный список ответственных.");
 if(ids.length)payload.push("responsibles",ids);
 if(initial){if(!uuidPattern.test(initial.version_id))throw new Error("Некорректная версия процесса.");payload.push("field_version",initial.version_id.toLowerCase(),"initial_fields",Object.entries(initial.values).sort(([a],[b])=>a.localeCompare(b)));}
 const fingerprint=await fingerprintOf(JSON.stringify(payload));
 const previous=readCreateAttempt(storage,userId);
 if(previous){
  if(previous.fingerprint!==fingerprint)throw new Error("Есть незавершённая отправка с другими данными. Повторите исходную отправку или проверьте список и явно сбросьте операцию.");
  return previous.operation_id;
 }
 const operation_id=newId();
 storage.setItem(storageKey(userId),JSON.stringify({operation_id,fingerprint}));
 return operation_id;
}
export function completeCreateAttempt(storage:AttemptStorage,userId:string,operationId:string):void{
 if(readCreateAttempt(storage,userId)?.operation_id===operationId)storage.removeItem(storageKey(userId));
}
export function discardCreateAttempt(storage:AttemptStorage,userId:string):void{
 storage.removeItem(storageKey(userId));
}

export const prepareCreateOverrideAttempt=(storage:AttemptStorage,userId:string,option:CreateOption,title:string,description:string,reason:string)=>
 prepareCreateAttempt(storage,userId,option,title,description,digest,()=>crypto.randomUUID(),reason);

export const prepareCreateMultiAttempt=(storage:AttemptStorage,userId:string,option:CreateOption,title:string,description:string,employees:string[],reason:string|null)=>prepareCreateAttempt(storage,userId,option,title,description,digest,()=>crypto.randomUUID(),reason,employees);

export const prepareConfiguredCreateAttempt=(storage:AttemptStorage,userId:string,option:CreateOption,title:string,description:string,employees:string[],reason:string|null,version_id:string,values:Record<string,string|boolean>)=>prepareCreateAttempt(storage,userId,option,title,description,digest,()=>crypto.randomUUID(),reason,employees,{version_id,values});
