import { Button } from "@/components/ui/button";

export type ResponsibleChoice={id:string;name:string};
/** Selection is independent of page; no implicit assignment from a candidate. */
export function ResponsiblePicker({label,selected,candidates,disabled,onChange}:{label:string;selected:ResponsibleChoice[];candidates:ResponsibleChoice[];disabled:boolean;onChange:(items:ResponsibleChoice[])=>void}){
 return <fieldset aria-label={label} disabled={disabled} className="space-y-2 rounded-md border p-2">
  <legend className="text-sm font-medium">{label}</legend>
  <p className="text-xs text-muted-foreground">Выбрано: {selected.length} / 100. Выбор сохраняется при смене страницы.</p>
  {selected.map(p=><div key={p.id} className="flex items-center justify-between gap-2 text-sm"><span>{p.name||p.id}</span><Button type="button" size="sm" variant="ghost" aria-label={"Снять выбор: "+p.name} onClick={()=>onChange(selected.filter(x=>x.id!==p.id))}>Убрать</Button></div>)}
  {!candidates.length&&<p className="text-xs text-muted-foreground">На этой странице нет доступных сотрудников.</p>}
  {candidates.map(p=><label key={p.id} className="flex gap-2 text-sm"><input type="checkbox" checked={selected.some(x=>x.id===p.id)} disabled={disabled||selected.length>=100&&!selected.some(x=>x.id===p.id)} onChange={e=>onChange(e.target.checked?[...selected.filter(x=>x.id!==p.id),p]:selected.filter(x=>x.id!==p.id))}/>{p.name}</label>)}
 </fieldset>;
}
