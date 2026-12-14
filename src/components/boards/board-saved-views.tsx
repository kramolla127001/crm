import {useRef,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {ErrorState,LoadingState} from "@/components/common";
import {applyBoardColumnLayout,defaultColumnLayout,setPersonalBoardDefault,saveBoardViewGrouped,normalizeBoardGrouping,type BoardGrouping,type BoardColumn,type BoardColumnLayout,archiveBoardView,archiveSharedBoardView,cardFieldKeys,defaultBoardFilters,listBoardViews,listSharedBoardViews,type BoardFilters,type CardField,type SavedBoardView} from "@/lib/api/canonical-boards";
const labels:Record<CardField,string>={number:"Номер заявки",process_name:"Доска",stage_name:"Этап",terminal:"Признак завершения"};
export function BoardSavedViews({userId,boardId,filters,personalFields,disabled,onApply,onSaved,columns=[],layout=defaultColumnLayout,grouping="none",shared=false,readOnly=false,manageFilters=false}:{userId:string;boardId:string;filters:BoardFilters;personalFields:CardField[]|null;disabled:boolean;shared?:boolean;readOnly?:boolean;manageFilters?:boolean;columns?:BoardColumn[];layout?:BoardColumnLayout;grouping?:BoardGrouping;onSaved?:()=>void;onApply:(filters:BoardFilters,fields:CardField[]|null,layout?:BoardColumnLayout,grouping?:BoardGrouping,name?:string)=>void}){
 const views=useQuery({queryKey:[shared?"canonical-board-shared-views":"canonical-board-views",userId,boardId],queryFn:async()=>shared?listSharedBoardViews(boardId):{...await listBoardViews(boardId),can_manage:true},retry:false,staleTime:0,gcTime:0});
 const [selected,setSelected]=useState<SavedBoardView|null>(null);
 const [draftFilters,setDraftFilters]=useState<BoardFilters>(filters);
 const activeFilters=manageFilters?draftFilters:filters;
 const [name,setName]=useState("");
 const [fields,setFields]=useState<CardField[]|null>(personalFields);
 const [draftGrouping,setDraftGrouping]=useState<BoardGrouping|null>(null);
 const [draftLayout,setDraftLayout]=useState<BoardColumnLayout>(layout);
 const ordered=applyBoardColumnLayout(columns,{column_order:draftLayout.column_order,hidden_columns:[]});
 const cleanLayout=():BoardColumnLayout=>({column_order:ordered.map(c=>c.id),hidden_columns:draftLayout.hidden_columns.filter(id=>columns.some(c=>c.id===id))});
 const allHidden=columns.length>0&&columns.every(c=>draftLayout.hidden_columns.includes(c.id));
 function moveColumn(id:string,delta:number){const ids=ordered.map(c=>c.id);const from=ids.indexOf(id),to=from+delta;if(from<0||to<0||to>=ids.length)return;const source=ids[from],target=ids[to];if(source===undefined||target===undefined)return;ids[from]=target;ids[to]=source;setDraftLayout(old=>({...old,column_order:ids}));}
 const [busy,setBusy]=useState(false);
 const [uncertain,setUncertain]=useState(false);
 const [message,setMessage]=useState("");
 const running=useRef(false);
 const locked=disabled||busy||uncertain||views.isFetching||views.isError||views.isPending;
 const canManage=!readOnly&&views.data?.can_manage===true;
 const stale=selected!==null&&!views.data?.items.some(v=>v.id===selected.id&&v.revision===selected.revision);
 function choose(view:SavedBoardView|null){setSelected(view);if(manageFilters)setDraftFilters(view?{search:view.search,terminal:view.terminal}:defaultBoardFilters);setDraftGrouping(view?normalizeBoardGrouping(view.group_by==="process"?"none":view.group_by):null);setName(view?.name??"");setFields(view?view.card_fields:personalFields);setDraftLayout(view?{column_order:view.column_order??[],hidden_columns:view.hidden_columns??[]}:layout);}
 async function reload(){
  const result=await views.refetch();
  if(result.isSuccess){choose(null);setUncertain(false);setMessage("");}
 }
 async function changeDefault(clear:boolean){
  if(readOnly||shared||running.current||locked||stale||(!clear&&(!selected||selected.requires_configuration===true)))return;
  running.current=true;setBusy(true);setMessage("");
  try{
   await setPersonalBoardDefault(boardId,clear?null:selected!.id,clear?null:selected!.revision);
   const result=await views.refetch();
   if(result.isError)throw result.error;
   const current=result.data?.items.find(v=>v.id===selected?.id)??null;
   choose(current);
   setMessage(clear?"Представление по умолчанию сброшено.":"Личное представление назначено по умолчанию.");
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось изменить представление по умолчанию.");}
  finally{running.current=false;setBusy(false);}
 }
 async function mutate(archive=false){
  if(!canManage||running.current||locked||stale||(!archive&&(!name.trim()||allHidden))||(archive&&!selected))return;
  if(archive&&!window.confirm(shared?"Архивировать общее представление? Оно исчезнет у всех пользователей доски.":"Архивировать личное представление? Заявки не изменятся."))return;
  running.current=true;setBusy(true);setMessage("");
  try{
   if(archive&&selected){await (shared?archiveSharedBoardView:archiveBoardView)(boardId,selected.id,selected.revision);choose(null);}
   else{const saved=await saveBoardViewGrouped(boardId,shared,{view_id:selected?.id??null,revision:selected?.revision??null,name,search:activeFilters.search,terminal:activeFilters.terminal,card_fields:fields},columns.length?cleanLayout():draftLayout,draftGrouping??grouping);choose(saved);}
   const result=await views.refetch();
   if(result.isError)throw result.error;
   setMessage(archive?"Представление архивировано.":"Представление сохранено.");onSaved?.();
  }catch(e){setUncertain(true);setMessage(e instanceof Error?e.message:"Не удалось сохранить представление.");}
  finally{running.current=false;setBusy(false);}
 }
 return <details className="rounded-md border p-3">
  <summary className="cursor-pointer font-medium">{shared?"Общие представления":"Мои представления"}</summary>
  <p className="my-2 text-sm text-muted-foreground">{shared?"До 20 общих шаблонов доски. Создаёт системный владелец, применяют сотрудники с доступом. Не сохраняйте конфиденциальный текст в общих фильтрах.":"До 20 личных представлений на доску. Сохраняются применённые фильтры и выбранное ниже оформление. Представления не расширяют права доступа."}</p>
  {views.isError?<ErrorState error={views.error} onRetry={()=>void reload()}/>:views.isPending?<LoadingState/>:null}
  <label className="block text-sm">Сохранённое представление<select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected?.id??""} disabled={locked} onChange={e=>choose(views.data?.items.find(v=>v.id===e.target.value)??null)}><option value="">{canManage?"Новое представление":"Выберите представление"}</option>{views.data?.items.map(v=><option key={v.id} value={v.id}>{v.name}{v.requires_configuration?" (требуется настройка)":v.is_default?" (по умолчанию)":""}</option>)}</select></label>
  {stale&&<p role="alert" className="text-sm text-destructive">Представление изменилось. Обновите список.</p>}
  {!manageFilters&&<div className="my-2 flex flex-wrap gap-2">
   <Button variant="outline" disabled={locked||stale||!selected||selected.requires_configuration===true} onClick={()=>{if(selected)onApply({search:selected.search,terminal:selected.terminal},selected.card_fields,{column_order:selected.column_order??[],hidden_columns:selected.hidden_columns??[]},normalizeBoardGrouping(selected.group_by==="process"?"none":selected.group_by),selected.name);}}>Открыть представление</Button>
   <Button variant="outline" disabled={locked} onClick={()=>onApply(defaultBoardFilters,null,defaultColumnLayout,"none")}>Общий вид доски</Button>
  </div>}
  {!shared&&!readOnly&&<div className="my-2 flex flex-wrap gap-2"><Button type="button" variant="outline" disabled={locked||stale||!selected||selected.is_default===true||selected.requires_configuration===true} onClick={()=>void changeDefault(false)}>Назначить по умолчанию</Button><Button type="button" variant="outline" disabled={locked||!views.data?.items.some(v=>v.is_default)} onClick={()=>void changeDefault(true)}>Сбросить вид по умолчанию</Button></div>}
  {canManage&&<><label className="block text-sm">Название представления<input className="mt-1 block w-full rounded-md border bg-background p-2" value={name} maxLength={120} disabled={locked} onChange={e=>setName(e.target.value)}/></label>
  {manageFilters?<div className="my-2 flex flex-wrap gap-3"><label className="block text-sm">Поиск шаблона<input className="mt-1 block rounded-md border bg-background p-2" maxLength={120} value={draftFilters.search} disabled={locked} onChange={e=>setDraftFilters(old=>({...old,search:e.target.value}))}/></label><label className="block text-sm">Состояние шаблона<select className="mt-1 block rounded-md border bg-background p-2" value={draftFilters.terminal===null?"all":draftFilters.terminal?"done":"active"} disabled={locked} onChange={e=>{const value=e.target.value;setDraftFilters(old=>({...old,terminal:value==="all"?null:value==="done"}));}}><option value="all">Все</option><option value="active">В работе</option><option value="done">Завершены</option></select></label></div>:<p className="my-2 text-sm">Текущий применённый фильтр: {filters.search||"без поиска"} · {filters.terminal===null?"все заявки":filters.terminal?"завершены":"в работе"}</p>}
  <label className="my-2 block text-sm">Группировка представления<select className="mt-1 block w-full rounded-md border bg-background p-2" value={draftGrouping??grouping} disabled={locked} onChange={e=>setDraftGrouping(normalizeBoardGrouping(e.target.value))}><option value="none">Без группировки</option><option value="priority">По приоритету</option><option value="responsible">По ответственным</option></select></label>
  <fieldset disabled={locked} className="space-y-2">
   <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={fields===null} onChange={e=>setFields(e.target.checked?null:[...cardFieldKeys])}/>Использовать общие поля доски</label>
   {fields!==null&&<div className="flex flex-wrap gap-3">{cardFieldKeys.map(key=><label key={key} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={fields.includes(key)} onChange={e=>setFields(old=>cardFieldKeys.filter(k=>k===key?e.target.checked:old?.includes(k)))}/>{labels[key]}</label>)}</div>}
  </fieldset>
  {columns.length>0&&<fieldset disabled={locked} className="my-3 space-y-2"><legend className="text-sm font-medium">Порядок и видимость колонок</legend>{ordered.map((column,index)=><div key={column.id} className="flex items-center gap-2"><label className="flex flex-1 items-center gap-2 text-sm"><input type="checkbox" checked={!draftLayout.hidden_columns.includes(column.id)} onChange={e=>{const visible=e.target.checked;setDraftLayout(old=>({...old,hidden_columns:visible?old.hidden_columns.filter(id=>id!==column.id):[...old.hidden_columns,column.id]}));}}/>{column.name}</label><Button type="button" size="sm" variant="outline" aria-label={"Поднять "+column.name} disabled={locked||index===0} onClick={()=>moveColumn(column.id,-1)}>↑</Button><Button type="button" size="sm" variant="outline" aria-label={"Опустить "+column.name} disabled={locked||index===ordered.length-1} onClick={()=>moveColumn(column.id,1)}>↓</Button></div>)}{allHidden&&<p role="alert" className="text-sm text-destructive">Оставьте хотя бы одну видимую колонку.</p>}<Button type="button" size="sm" variant="outline" onClick={()=>setDraftLayout(defaultColumnLayout)}>Стандартный порядок</Button></fieldset>}
  </>}
  {message&&<p role="status" className="my-2 text-sm">{message}</p>}
  <div className="mt-3 flex flex-wrap gap-2">
   {canManage&&<><Button disabled={locked||stale||!name.trim()||allHidden} onClick={()=>void mutate()}>{selected?"Обновить представление":"Сохранить представление"}</Button>
   <Button variant="outline" disabled={locked||stale||!selected} onClick={()=>void mutate(true)}>Архивировать представление</Button></>}
   <Button variant="outline" disabled={busy||disabled} onClick={()=>void reload()}>Обновить список представлений</Button>
  </div>
 </details>;
}
