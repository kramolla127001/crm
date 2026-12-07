import {useRef,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {ErrorState,LoadingState} from "@/components/common";
import {archiveBoardView,cardFieldKeys,defaultBoardFilters,listBoardViews,saveBoardView,type BoardFilters,type CardField,type SavedBoardView} from "@/lib/api/canonical-boards";
const labels:Record<CardField,string>={number:"Номер заявки",process_name:"Процесс",stage_name:"Этап",terminal:"Признак завершения"};
export function BoardSavedViews({userId,boardId,filters,personalFields,disabled,onApply}:{userId:string;boardId:string;filters:BoardFilters;personalFields:CardField[]|null;disabled:boolean;onApply:(filters:BoardFilters,fields:CardField[]|null)=>void}){
 const views=useQuery({queryKey:["canonical-board-views",userId,boardId],queryFn:()=>listBoardViews(boardId),retry:false,staleTime:0,gcTime:0});
 const [selected,setSelected]=useState<SavedBoardView|null>(null);
 const [name,setName]=useState("");
 const [fields,setFields]=useState<CardField[]|null>(personalFields);
 const [busy,setBusy]=useState(false);
 const [uncertain,setUncertain]=useState(false);
 const [message,setMessage]=useState("");
 const running=useRef(false);
 const locked=disabled||busy||uncertain||views.isFetching||views.isError||views.isPending;
 const stale=selected!==null&&!views.data?.items.some(v=>v.id===selected.id&&v.revision===selected.revision);
 function choose(view:SavedBoardView|null){setSelected(view);setName(view?.name??"");setFields(view?view.card_fields:personalFields);}
 async function reload(){
  const result=await views.refetch();
  if(result.isSuccess){choose(null);setUncertain(false);setMessage("");}
 }
 async function mutate(archive=false){
  if(running.current||locked||stale||(!archive&&!name.trim())||(archive&&!selected))return;
  if(archive&&!window.confirm("Архивировать личное представление? Заявки не изменятся."))return;
  running.current=true;setBusy(true);setMessage("");
  try{
   if(archive&&selected){await archiveBoardView(boardId,selected.id,selected.revision);choose(null);}
   else{const saved=await saveBoardView(boardId,{view_id:selected?.id??null,revision:selected?.revision??null,name,search:filters.search,terminal:filters.terminal,card_fields:fields});choose(saved);}
   const result=await views.refetch();
   if(result.isError)throw result.error;
   setMessage(archive?"Представление архивировано.":"Представление сохранено.");
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось сохранить представление.");}
  finally{running.current=false;setBusy(false);}
 }
 return <details className="rounded-md border p-3">
  <summary className="cursor-pointer font-medium">Мои представления</summary>
  <p className="my-2 text-sm text-muted-foreground">До 20 личных представлений на доску. Сохраняются применённые фильтры и выбранное ниже оформление. Представления не расширяют права доступа.</p>
  {views.isError?<ErrorState error={views.error} onRetry={()=>void reload()}/>:views.isPending?<LoadingState/>:null}
  <label className="block text-sm">Сохранённое представление<select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected?.id??""} disabled={locked} onChange={e=>choose(views.data?.items.find(v=>v.id===e.target.value)??null)}><option value="">Новое представление</option>{views.data?.items.map(v=><option key={v.id} value={v.id}>{v.name}</option>)}</select></label>
  {stale&&<p role="alert" className="text-sm text-destructive">Представление изменилось. Обновите список.</p>}
  <div className="my-2 flex flex-wrap gap-2">
   <Button variant="outline" disabled={locked||stale||!selected} onClick={()=>{if(selected)onApply({search:selected.search,terminal:selected.terminal},selected.card_fields);}}>Открыть представление</Button>
   <Button variant="outline" disabled={locked} onClick={()=>onApply(defaultBoardFilters,null)}>Общий вид доски</Button>
  </div>
  <label className="block text-sm">Название представления<input className="mt-1 block w-full rounded-md border bg-background p-2" value={name} maxLength={120} disabled={locked} onChange={e=>setName(e.target.value)}/></label>
  <p className="my-2 text-sm">Текущий применённый фильтр: {filters.search||"без поиска"} · {filters.terminal===null?"все заявки":filters.terminal?"завершены":"в работе"}</p>
  <fieldset disabled={locked} className="space-y-2">
   <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={fields===null} onChange={e=>setFields(e.target.checked?null:[...cardFieldKeys])}/>Использовать общие поля доски</label>
   {fields!==null&&<div className="flex flex-wrap gap-3">{cardFieldKeys.map(key=><label key={key} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={fields.includes(key)} onChange={e=>setFields(old=>cardFieldKeys.filter(k=>k===key?e.target.checked:old?.includes(k)))}/>{labels[key]}</label>)}</div>}
  </fieldset>
  {message&&<p role="status" className="my-2 text-sm">{message}</p>}
  <div className="mt-3 flex flex-wrap gap-2">
   <Button disabled={locked||stale||!name.trim()} onClick={()=>void mutate()}>{selected?"Обновить представление":"Сохранить представление"}</Button>
   <Button variant="outline" disabled={locked||stale||!selected} onClick={()=>void mutate(true)}>Архивировать представление</Button>
   <Button variant="outline" disabled={busy||disabled} onClick={()=>void reload()}>Обновить список представлений</Button>
  </div>
 </details>;
}
