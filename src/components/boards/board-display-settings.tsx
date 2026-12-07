import { useRef,useState } from "react";
import { Button } from "@/components/ui/button";
import { cardFieldKeys,saveBoardDisplay,type BoardDisplay,type CardField } from "@/lib/api/canonical-boards";

const labels:Record<CardField,string>={number:"Номер заявки",process_name:"Процесс",stage_name:"Этап",terminal:"Признак завершения"};
export function BoardDisplaySettings({boardId,display,disabled,onRefresh}:{boardId:string;display:BoardDisplay;disabled:boolean;onRefresh:()=>Promise<unknown>}){
 const [fields,setFields]=useState(display.card_fields);
 const [busy,setBusy]=useState(false);
 const [uncertain,setUncertain]=useState(false);
 const [message,setMessage]=useState("");
 const running=useRef(false);
 const locked=disabled||busy||uncertain||display.configuration_revision===undefined;
 const dirty=JSON.stringify(fields)!==JSON.stringify(display.card_fields);
 async function submit(){
  if(running.current||locked||!dirty||display.configuration_revision===undefined)return;
  running.current=true;setBusy(true);setMessage("");
  try{
   await saveBoardDisplay(boardId,display.configuration_revision,fields);
   // Do not retry the mutation if refresh fails.
   setUncertain(true);setMessage("Настройки сохранены. Обновите доску при необходимости.");
   await onRefresh();
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось сохранить настройки.");}
  finally{running.current=false;setBusy(false);}
 }
 return <details className="rounded-md border p-3">
  <summary className="cursor-pointer font-medium">Поля карточек</summary>
  <p className="my-2 text-sm text-muted-foreground">Название обязательно. Настройки общие для этой доски и не меняют права доступа.</p>
  <fieldset disabled={locked} className="flex flex-wrap gap-3">
   {cardFieldKeys.map(key=><label key={key} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={fields.includes(key)} onChange={e=>setFields(old=>cardFieldKeys.filter(k=>k===key?e.target.checked:old.includes(k)))}/>{labels[key]}</label>)}
  </fieldset>
  {message&&<p role="status" className="my-2 text-sm">{message}</p>}
  <div className="mt-3 flex gap-2"><Button disabled={locked||!dirty} onClick={()=>void submit()}>Сохранить поля</Button>
  {uncertain&&<Button variant="outline" disabled={busy||disabled} onClick={()=>void onRefresh()}>Обновить настройки</Button>}</div>
 </details>;
}
