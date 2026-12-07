import { useState } from "react";
import { Button } from "@/components/ui/button";
import type { EditorRole, ProcessGraph, ProcessTransition } from "@/lib/api/processes";

type Props={graph:ProcessGraph;roles:EditorRole[];disabled:boolean;onSave:(edge:ProcessTransition,roles:string[])=>void};
const keyOf=(e:ProcessTransition)=>e.from_stage_id+":"+e.to_stage_id;
export function PublishedTransitionAccess({graph,roles,disabled,onSave}:Props){
 const [selected,setSelected]=useState("");
 const edge=graph.transitions.find(e=>keyOf(e)===selected);
 const nameOf=(id:string)=>graph.stages.find(s=>s.id===id)?.name??id;
 return <section className="space-y-3 rounded-lg border bg-card p-4">
  <h2 className="font-semibold">Доступ к опубликованным переходам</h2>
  <p className="text-sm text-muted-foreground">Изменения вступают в силу для заявок этой версии без перепубликации. Этапы, связи и условия переходов остаются неизменными. Для выполнения перехода также необходимо разрешение роли на операцию и соответствующую область доступа.</p>
  <label className="block text-sm">Переход
   <select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected} disabled={disabled}
     onChange={e=>{if(edge&&!window.confirm("Выбрать другой переход? Несохранённые изменения прав будут потеряны."))return;setSelected(e.target.value);}}>
    <option value="">Выберите переход</option>
    {graph.transitions.map(e=><option key={keyOf(e)} value={keyOf(e)}>{nameOf(e.from_stage_id)} → {nameOf(e.to_stage_id)}</option>)}
   </select>
  </label>
  {edge&&<AccessEditor key={keyOf(edge)+":"+JSON.stringify(edge.allowed_roles)} edge={edge} roles={roles} disabled={disabled} onSave={onSave}/>}
 </section>;
}
function AccessEditor({edge,roles,disabled,onSave}:{edge:ProcessTransition;roles:EditorRole[];disabled:boolean;onSave:Props["onSave"]}){
 const [selected,setSelected]=useState(edge.allowed_roles);
 const eligible=new Set(roles.map(r=>r.slug));
 const stale=selected.filter(s=>!eligible.has(s));
 const choices=[...roles,...edge.allowed_roles.filter(s=>!eligible.has(s)).map(s=>({slug:s,name:s+" (недоступная роль)"}))];
 const changed=JSON.stringify([...selected].sort())!==JSON.stringify([...edge.allowed_roles].sort());
 return <div className="space-y-3 rounded-md border bg-background p-3">
  <fieldset disabled={disabled} className="space-y-2">
   <legend className="text-sm font-medium">Разрешённые роли</legend>
   {choices.map(r=><label key={r.slug} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={selected.includes(r.slug)}
     disabled={!eligible.has(r.slug)&&!selected.includes(r.slug)} onChange={e=>setSelected(old=>e.target.checked?[...new Set([...old,r.slug])]:old.filter(s=>s!==r.slug))}/>{r.name}</label>)}
   {!choices.length&&<p className="text-sm text-muted-foreground">Создайте роль в разделе «Роли и разрешения».</p>}
  </fieldset>
  {stale.length>0&&<p className="text-sm text-muted-foreground">Перед сохранением снимите недоступные роли.</p>}
  {!selected.length&&<p className="text-sm text-muted-foreground">Переход будет запрещён всем ролям.</p>}
  <Button type="button" disabled={disabled||!changed||stale.length>0} onClick={()=>{
   if(window.confirm("Изменить доступ к переходу в опубликованной версии? Настройка сразу применяется к существующим заявкам этой версии."))onSave(edge,selected);
  }}>Сохранить доступ</Button>
 </div>;
}
