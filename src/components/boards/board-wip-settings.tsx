import { useState,useRef } from "react";
import { Button } from "@/components/ui/button";
import { setBoardWipWarning,type BoardWipWarning } from "@/lib/api/wip";
import type { BoardColumn } from "@/lib/api/canonical-boards";
export function BoardWipStatus({warning}:{warning:BoardWipWarning|undefined}){
 if(!warning||warning.warning_limit===null||warning.visible_active_count===null)return null;
 return <div className="space-y-1 text-xs">
  <p className={warning.warning?"font-medium text-amber-700 dark:text-amber-400":"text-muted-foreground"}>Доступные активные заявки: {warning.visible_active_count} / {warning.warning_limit}</p>
  {warning.warning&&<p className="text-amber-700 dark:text-amber-400">Информационный лимит достигнут. Переход не блокируется.</p>}
 </div>;
}
type Props={boardId:string;columns:BoardColumn[];items:BoardWipWarning[];revision:string;disabled:boolean;onRefresh:()=>Promise<unknown>};
export function BoardWipSettings({boardId,columns,items,revision,disabled,onRefresh}:Props){
 const [column,setColumn]=useState("");
 const [limit,setLimit]=useState("");
 const [busy,setBusy]=useState(false);
 const [uncertain,setUncertain]=useState(false);
 const [error,setError]=useState("");
 const running=useRef(false);
 const previous=items.find(i=>i.column_id===column)?.warning_limit??null;
 const parsed=limit===""?null:Number(limit);
 const valid=!!column&&columns.some(c=>c.id===column)&&(parsed===null||(/^[1-9][0-9]{0,6}$/.test(limit)&&Number.isInteger(parsed)&&parsed<=1000000));
 const locked=disabled||busy||uncertain;
 async function save(){
  if(running.current||locked||!valid||parsed===previous)return;
  running.current=true;setBusy(true);setError("");
  try{
   const result=await setBoardWipWarning(boardId,column,revision,parsed);
   if(result.column_id!==column||result.warning_limit!==parsed)throw new Error("Сервер вернул неожиданный результат.");
   setUncertain(true);await onRefresh();
  }catch(e){setError(e instanceof Error?e.message:"Не удалось сохранить лимит.");setUncertain(true);}
  finally{running.current=false;setBusy(false);}
 }
 return <details className="rounded-md border p-3">
  <summary className="cursor-pointer font-medium text-sm">Информационные WIP-лимиты</summary>
  <form className="mt-3 space-y-3" onSubmit={e=>{e.preventDefault();void save();}}>
   <p className="text-sm text-muted-foreground">Порог предупреждения не ограничивает движение заявок. Пустое значение отключает предупреждение.</p>
   <label className="block text-sm">Колонка<select className="mt-1 block w-full rounded-md border bg-background p-2" value={column} disabled={locked} onChange={e=>{const id=e.target.value;setColumn(id);setLimit(items.find(i=>i.column_id===id)?.warning_limit?.toString()??"");}}>
    <option value="">Выберите колонку</option>{columns.map(c=><option key={c.id} value={c.id}>{c.name}</option>)}
   </select></label>
   <label className="block text-sm">Лимит предупреждения<input className="mt-1 block w-full rounded-md border bg-background p-2" inputMode="numeric" value={limit} disabled={locked||!column} onChange={e=>setLimit(e.target.value)}/></label>
   {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
   {uncertain&&<p className="text-sm">Перед повторным сохранением обновите настройки.</p>}
   <div className="flex gap-2"><Button type="submit" disabled={locked||!valid||parsed===previous}>Сохранить лимит</Button><Button type="button" variant="outline" disabled={busy} onClick={()=>void onRefresh().catch(e=>{setError(e instanceof Error?e.message:"Не удалось обновить настройки.");setUncertain(true);})}>Обновить настройки WIP</Button></div>
  </form>
 </details>;
}
