import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useState,useEffect,useId,type ReactNode } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { ErrorState,LoadingState } from "@/components/common";
import { getRequestFields,type FieldValue,type RequestField,type RequestFieldsPage } from "@/lib/api/requests";
import { LocalApiError } from "@/lib/local-client";

export function validFieldValue(f:RequestField,v:FieldValue):boolean{
 if(v===null)return true;
 if(f.kind==="boolean")return typeof v==="boolean";
 if(typeof v!=="string")return false;
 if(f.kind==="text")return v.length<=500&&!!v.trim()&&!Array.from(v).some(ch=>{const code=ch.charCodeAt(0);return code<=31||code===127;});
 if(f.kind==="multiline")return v.length<=10000&&!!v.trim();
 if(f.kind==="integer")return /^-?(0|[1-9][0-9]{0,17})$/.test(v)&&v!=="-0";
 if(f.kind==="decimal")return /^-?(0|[1-9][0-9]{0,17})([.][0-9]{1,6})?$/.test(v)&&!(/^-0([.]0+)?$/).test(v);
 if(f.kind==="select")return f.options.some(o=>o.id===v);
 if(f.kind==="date"){
  if(!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(v)||v.startsWith("0000"))return false;
  const d=new Date(v+"T00:00:00Z");
  return !Number.isNaN(d.getTime())&&d.toISOString().slice(0,10)===v;
 }
 return false;
}
type Props={accessRevision?:string|undefined;boardId?:string|null|undefined;userId:string;requestId:string;revision:string;disabled:boolean;onSave:(patch:Record<string,FieldValue>)=>void;onDirty:(dirty:boolean)=>void};
export function RequestFields({accessRevision,boardId,userId,requestId,revision,disabled,onSave,onDirty}:Props){
 const query=useQuery({queryKey:["canonical-request-fields",userId,requestId,revision,accessRevision??null,boardId??null],queryFn:()=>getRequestFields(requestId,boardId),...requestAccessRefresh});
 // Hide field values while rechecking, retaining a draft only if the
 // response keeps the same request revision and authorized field projection.
 if(query.isError){if(query.error instanceof LocalApiError&&query.error.status===503)return null;return <ErrorState error={query.error} onRetry={()=>query.refetch()}/>;}
 if(query.isPending||!query.isFetchedAfterMount)return <LoadingState/>;
 if(typeof accessRevision!=="string"||query.data.access_revision!==accessRevision||query.data.revision!==revision)return <p role="alert" className="text-sm">Поля изменились. Обновите заявку.</p>;
 const fieldAccess=JSON.stringify(query.data.items.map(f=>[f.key,f.editable,f.kind,f.options]));
 return <>{query.isFetching&&<LoadingState/>}<div hidden={query.isFetching}>
  <FieldEditor key={revision+":"+accessRevision+":"+fieldAccess} page={query.data} disabled={disabled||query.isFetching} onSave={onSave} onDirty={onDirty}/>
 </div></>;
}
/** The server supplies only authorized fields, already in the selected form order. */
export function FieldSections<T extends RequestField>({items,renderField}:{items:T[];renderField:(field:T)=>ReactNode}){
 const [selected,setSelected]=useState<string|null>(null);
 const tabs=new Map<string,{label:string;fields:T[]}>();
 for(const field of items){
  const key=field.tab_id??"";
  const group=tabs.get(key);
  if(group)group.fields.push(field);else tabs.set(key,{label:field.tab_label??"Общие поля",fields:[field]});
 }
 const explicit=items.some(f=>f.tab_id!==undefined);
 const active=selected!==null&&tabs.has(selected)?selected:null;
 const shown=Array.from(tabs).filter(([id])=>active===null||active===id);
 function sections(fields:T[]){
  const groups=new Map<string,{label:string;fields:T[]}>();
  for(const field of fields){
   const key=field.section_id!==undefined?"id:"+field.section_id:"label:"+(field.section??"");
   const group=groups.get(key);
   if(group)group.fields.push(field);else groups.set(key,{label:field.section??"",fields:[field]});
  }
  return Array.from(groups,([key,g])=><div key={key} className="space-y-2">
   {(g.label||groups.size>1)&&<h5 className="text-sm font-semibold">{g.label||"Общие поля"}</h5>}
   {g.fields.map(renderField)}
  </div>);
 }
 return <div className="space-y-3">
  {explicit&&tabs.size>1&&<div role="group" aria-label="Вкладки полей" className="flex flex-wrap gap-2">
   <Button type="button" size="sm" variant={active===null?"default":"outline"} aria-pressed={active===null} onClick={()=>setSelected(null)}>Все поля</Button>
   {Array.from(tabs,([id,t])=><Button key={id} type="button" size="sm" variant={active===id?"default":"outline"} aria-pressed={active===id} onClick={()=>setSelected(id)}>{t.label}</Button>)}
  </div>}
  {shown.map(([id,t])=><div key={id} className="space-y-3">
   {explicit&&(id!==""||tabs.size>1)&&<h4 className="font-medium">{t.label}</h4>}
   {sections(t.fields)}
  </div>)}
 </div>;
}
export function FieldEditor({page,disabled,onSave,onDirty,onEditing}:{page:RequestFieldsPage;disabled:boolean;onSave:(patch:Record<string,FieldValue>)=>void;onDirty:(dirty:boolean)=>void;onEditing?:(dirty:boolean)=>void}){
 const [draft,setDraft]=useState<Record<string,FieldValue>>({});
 useEffect(()=>()=>{onDirty(false);onEditing?.(false);},[onDirty,onEditing]);
 const keys=Object.keys(draft);
 const changed=keys.length>0;
 const valid=keys.every(k=>{const f=page.items.find(x=>x.key===k);return !!f&&f.editable&&validFieldValue(f,draft[k]??null);});
 function edit(f:RequestField,v:FieldValue){
  if(disabled||!f.editable)return;
  const next={...draft};if(v===f.value)delete next[f.key];else next[f.key]=v;
  setDraft(next);onDirty(Object.keys(next).length>0);onEditing?.(Object.keys(next).length>0);
 }
 if(!page.items.length)return null;
 return <section className="space-y-3 rounded-md border p-3" aria-label="Пользовательские поля">
  <h4 className="font-medium">Пользовательские поля</h4>
  <FieldSections items={page.items} renderField={f=>{
   const value=Object.hasOwn(draft,f.key)?draft[f.key]??null:f.value;
   const locked=disabled||!f.editable;
   return <FieldControl key={f.key} f={f} value={value} disabled={locked} onChange={v=>edit(f,v)}/>;
  }}/>
  {changed&&<div className="flex gap-2"><Button type="button" disabled={disabled||!valid} onClick={()=>onSave(draft)}>Сохранить поля</Button><Button type="button" variant="outline" disabled={disabled} onClick={()=>{setDraft({});onDirty(false);onEditing?.(false);}}>Отменить изменения</Button></div>}
 </section>;
}

export function FieldControl({f,value,disabled:locked,required=false,onChange}:{f:RequestField;value:FieldValue;disabled:boolean;required?:boolean;onChange:(v:FieldValue)=>void}){
 const helpId=useId();
 const describedBy=f.help_text?helpId:undefined;
 const shown=f.kind==="boolean"?(value===null?"":value?"true":"false"):typeof value==="string"?value:"";
   return <div className="space-y-1" >
    <label className="block text-sm">{f.label}{required?" *":""}
     {f.kind==="multiline"?<textarea aria-describedby={describedBy} className="mt-1 block w-full rounded-md border bg-background p-2" maxLength={10000} value={shown} disabled={locked} onChange={e=>onChange(e.target.value||null)}/>:
     f.kind==="boolean"?<select aria-describedby={describedBy} className="mt-1 block w-full rounded-md border bg-background p-2" value={shown} disabled={locked} onChange={e=>onChange(e.target.value===""?null:e.target.value==="true")}><option value="">Не заполнено</option><option value="true">Да</option><option value="false">Нет</option></select>:
     f.kind==="select"?<select aria-describedby={describedBy} className="mt-1 block w-full rounded-md border bg-background p-2" value={shown} disabled={locked} onChange={e=>onChange(e.target.value||null)}><option value="">Не заполнено</option>{f.options.map(o=><option key={o.id} value={o.id}>{o.label}</option>)}</select>:
     <Input aria-describedby={describedBy} className="mt-1" type={f.kind==="date"?"date":"text"} inputMode={f.kind==="integer"?"numeric":f.kind==="decimal"?"decimal":undefined} value={shown} maxLength={f.kind==="text"?500:f.kind==="date"?10:26} disabled={locked} onChange={e=>onChange(e.target.value||null)}/>}
    </label>
    {!!f.help_text&&<p id={helpId} className="whitespace-pre-wrap break-words text-xs text-muted-foreground">{f.help_text}</p>}
    {!validFieldValue(f,value)&&<p role="alert" className="text-xs text-destructive">Некорректное значение.</p>}
    {!f.editable&&<p className="text-xs text-muted-foreground">Только просмотр</p>}
   </div>;
}
