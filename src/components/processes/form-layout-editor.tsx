import {useState} from "react";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {FieldSections,FieldControl} from "@/components/requests/request-fields";
import {effectiveFieldAccess,formLayoutProblems,type FormLayout,type FormTab,type FormContext,type FieldDefinition,type EditorRole,type ProcessStage} from "@/lib/api/processes";
import type {RequestField} from "@/lib/api/requests";
const makeId=(prefix:string)=>prefix+"_"+crypto.randomUUID().replaceAll("-","");
function moved<T>(items:T[],index:number,delta:number):T[]{
 const next=[...items];const to=index+delta;
 if(to<0||to>=next.length)return next;
 [next[index],next[to]]=[next[to]!,next[index]!];return next;
}
type Props={layout:FormLayout;fields:FieldDefinition[];roles:EditorRole[];stages:ProcessStage[];readOnly:boolean;onChange:(layout:FormLayout)=>void};
export function FormLayoutEditor({layout,fields,roles,stages,readOnly,onChange}:Props){
 const [context,setContext]=useState<FormContext>("detail");
 const [role,setRole]=useState("");
 const [stage,setStage]=useState("");
 const roleId=roles.some(r=>r.slug===role)?role:roles[0]?.slug??"";
 const stageObj=context==="create"?stages.find(s=>s.is_initial):(stages.find(s=>s.id===stage)??stages[0]);
 const tabs=layout[context]??[];
 const explicit=layout[context]!==undefined;
 const assigned=new Set(tabs.flatMap(t=>t.sections.flatMap(s=>s.field_keys)));
 const unused=fields.filter(f=>!assigned.has(f.key));
 const change=(next:FormTab[])=>onChange({...layout,[context]:next});
 const patchTab=(id:string,patch:Partial<FormTab>)=>change(tabs.map(t=>t.id===id?{...t,...patch}:t));
 const preview:RequestField[]=[];
 const visible=fields.filter(f=>{
  const mode=effectiveFieldAccess(f,stageObj?.id??"",roleId);
  return context==="create"?mode==="edit":mode!=="hidden";
 });
 const project=(f:FieldDefinition):RequestField=>({key:f.key,label:f.label,kind:f.kind,options:f.options,...(f.help_text!==undefined?{help_text:f.help_text}:{}),editable:effectiveFieldAccess(f,stageObj?.id??"",roleId)==="edit"&&!stageObj?.is_terminal,value:null});
 if(explicit){
  for(const t of tabs)for(const s of t.sections)for(const k of s.field_keys){
   const f=visible.find(x=>x.key===k);
   if(f)preview.push({...project(f),tab_id:t.id,tab_label:t.label.trim(),section_id:s.id,section:s.label.trim()});
  }
  for(const f of visible)if(!assigned.has(f.key))preview.push({...project(f),section:""});
 }else{
  const ordered=[...visible].sort((a,b)=>context==="create"?(a.create_position??fields.indexOf(a))-(b.create_position??fields.indexOf(b)):fields.indexOf(a)-fields.indexOf(b));
  for(const f of ordered)preview.push({...project(f),section:(context==="create"?f.create_section??f.detail_section:f.detail_section)?.trim()??""});
 }
 return <section className="space-y-3 rounded-lg border bg-card p-4">
  <h2 className="font-semibold">Конструктор вкладок и секций</h2>
  <label className="block text-sm">Форма<select className="ml-2 rounded-md border bg-background p-2" value={context} onChange={e=>setContext(e.target.value as FormContext)}><option value="detail">Карточка заявки</option><option value="create">Создание заявки</option></select></label>
  <fieldset disabled={readOnly} className="space-y-3">
   <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={explicit} onChange={e=>{if(e.target.checked)change([]);else{const next={...layout};delete next[context];onChange(next);}}}/>Использовать отдельную компоновку вкладок</label>
   {explicit&&<>
    <p className="text-sm text-muted-foreground">Поля вне секций отображаются в общих полях. Удаление вкладки или секции не удаляет поля и значения.</p>
    {tabs.map((tab,ti)=><div key={tab.id} className="space-y-2 rounded-md border p-3">
     <label className="block text-sm">Название вкладки<Input value={tab.label} maxLength={120} onChange={e=>patchTab(tab.id,{label:e.target.value})}/></label>
     {!readOnly&&<div className="flex flex-wrap gap-2"><Button type="button" size="sm" variant="outline" disabled={ti===0} onClick={()=>change(moved(tabs,ti,-1))}>Вкладка выше</Button><Button type="button" size="sm" variant="outline" disabled={ti===tabs.length-1} onClick={()=>change(moved(tabs,ti,1))}>Вкладка ниже</Button><Button type="button" size="sm" variant="ghost" onClick={()=>change(tabs.filter(t=>t.id!==tab.id))}>Удалить вкладку</Button></div>}
     {tab.sections.map((s,si)=>{
      const patch=(changes:Partial<typeof s>)=>patchTab(tab.id,{sections:tab.sections.map(x=>x.id===s.id?{...x,...changes}:x)});
      return <div key={s.id} className="space-y-2 rounded-md border p-3">
       <label className="block text-sm">Название секции<Input value={s.label} maxLength={120} onChange={e=>patch({label:e.target.value})}/></label>
       {s.field_keys.map((k,i)=><div key={k} className="flex flex-wrap items-center gap-2 text-sm"><span>{fields.find(f=>f.key===k)?.label??k}</span>{!readOnly&&<><Button type="button" size="sm" variant="outline" disabled={i===0} onClick={()=>patch({field_keys:moved(s.field_keys,i,-1)})}>Поле выше</Button><Button type="button" size="sm" variant="outline" disabled={i===s.field_keys.length-1} onClick={()=>patch({field_keys:moved(s.field_keys,i,1)})}>Поле ниже</Button><Button type="button" size="sm" variant="ghost" onClick={()=>patch({field_keys:s.field_keys.filter(x=>x!==k)})}>Убрать из секции</Button></>}</div>)}
       {!readOnly&&<>
        <label className="block text-sm">Добавить поле в секцию<select className="ml-2 rounded-md border bg-background p-2" value="" disabled={!unused.length} onChange={e=>{if(e.target.value)patch({field_keys:[...s.field_keys,e.target.value]});}}><option value="">Выберите поле</option>{unused.map(f=><option key={f.key} value={f.key}>{f.label}</option>)}</select></label>
        <div className="flex flex-wrap gap-2"><Button type="button" size="sm" variant="outline" disabled={si===0} onClick={()=>patchTab(tab.id,{sections:moved(tab.sections,si,-1)})}>Секция выше</Button><Button type="button" size="sm" variant="outline" disabled={si===tab.sections.length-1} onClick={()=>patchTab(tab.id,{sections:moved(tab.sections,si,1)})}>Секция ниже</Button><Button type="button" size="sm" variant="ghost" onClick={()=>patchTab(tab.id,{sections:tab.sections.filter(x=>x.id!==s.id)})}>Удалить секцию</Button></div>
       </>}
      </div>;
     })}
     {!readOnly&&<Button type="button" size="sm" variant="outline" disabled={tabs.reduce((n,t)=>n+t.sections.length,0)>=50} onClick={()=>patchTab(tab.id,{sections:[...tab.sections,{id:makeId("section"),label:"Новая секция",field_keys:[]}]})}>Добавить секцию</Button>}
    </div>)}
    {!readOnly&&<Button type="button" variant="outline" disabled={tabs.length>=20} onClick={()=>change([...tabs,{id:makeId("tab"),label:"Новая вкладка",sections:[]}])}>Добавить вкладку</Button>}
    <p className="text-sm">Поля вне секций: {unused.map(f=>f.label).join(", ")||"нет"}</p>
   </>}
  </fieldset>
  {formLayoutProblems(layout,fields).map(error=><p key={error} role="alert" className="text-sm text-destructive">{error}</p>)}
  <div className="space-y-2 rounded-md border p-3">
   <h3 className="font-medium">Предварительный просмотр</h3>
   <p className="text-xs text-muted-foreground">Симуляция прав поля выбранной роли и этапа. Не проверяет персональные области доступа; реальная заявка всегда проверяется сервером. Без реальных значений.</p>
   <label className="block text-sm">Роль для просмотра<select className="ml-2 rounded-md border bg-background p-2" value={roleId} onChange={e=>setRole(e.target.value)}>{roles.map(r=><option key={r.slug} value={r.slug}>{r.name}</option>)}</select></label>
   {context==="detail"&&<label className="block text-sm">Этап для просмотра<select className="ml-2 rounded-md border bg-background p-2" value={stageObj?.id??""} onChange={e=>setStage(e.target.value)}>{stages.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select></label>}
   {!roleId||!stageObj||!preview.length?<p className="text-sm text-muted-foreground">Нет доступных полей для просмотра.</p>:<FieldSections key={context} items={preview} renderField={f=><FieldControl key={f.key} f={f} value={null} disabled required={context==="create"&&fields.find(x=>x.key===f.key)?.required_at_create===true} onChange={()=>{}}/>}/>}
  </div>
 </section>;
}
