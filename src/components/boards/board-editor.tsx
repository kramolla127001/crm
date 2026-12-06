import { useState, type FormEvent } from "react";
import { Input } from "@/components/ui/input";
import { Button } from "@/components/ui/button";
import { colors, type Board, type Stage } from "@/lib/api/boards";

type Props = { board: Board; busy: boolean; publish:(name:string, stages:Stage[], revision:number)=>Promise<void>; cancel:()=>void };

export function BoardEditor({board,busy,publish,cancel}:Props) {
  const [draft] = useState(board);
  const [name,setName] = useState(draft.name);
  const [stages,setStages] = useState(draft.stages);
  function update(id:string, patch:Partial<Stage>) {
    setStages(rows=>rows.map(row=>row.id===id?{...row,...patch}:row));
  }
  function reorder(index:number, offset:number) {
    const rows=[...stages];
    const [stage]=rows.splice(index,1);
    rows.splice(index+offset,0,stage!);
    setStages(rows);
  }
  function remove(id:string) {
    setStages(rows=>rows.filter(s=>s.id!==id).map(s=>({...s,next:s.next.filter(n=>n!==id)})));
  }
  function submit(e:FormEvent) {
    e.preventDefault();
    void publish(name,stages,draft.revision);
  }
  return <form onSubmit={submit} className="space-y-4 rounded-xl border bg-card p-5">
    <h2 className="text-lg font-semibold">Настройки воронки</h2>
    <label className="block space-y-1">Название воронки<Input required maxLength={100} value={name} onChange={e=>setName(e.target.value)}/></label>
    <p className="text-sm text-muted-foreground">Новые заявки попадают в первую колонку. Этап без исходящих переходов завершает заявку.</p>
    {stages.map((s,i)=><fieldset key={s.id} className="space-y-3 rounded-lg border-l-4 bg-muted/50 p-4" style={{borderLeftColor:colors[s.color].value}}>
      <legend className="px-1 text-sm font-medium">Колонка {i+1}</legend>
      <div className="flex flex-wrap items-end gap-3">
        <label className="min-w-40 flex-1 text-sm">Название<Input required maxLength={80} value={s.name} onChange={e=>update(s.id,{name:e.target.value})}/></label>
        <label className="text-sm">Цвет<select className="block rounded-md border bg-background p-2" value={s.color} onChange={e=>update(s.id,{color:e.target.value as Stage["color"]})}>
          {Object.entries(colors).map(([k,c])=><option key={k} value={k}>{c.label}</option>)}</select></label>
        <Button type="button" variant="outline" disabled={!i} aria-label={`Поднять ${s.name}`} onClick={()=>reorder(i,-1)}>↑</Button>
        <Button type="button" variant="outline" disabled={i===stages.length-1} aria-label={`Опустить ${s.name}`} onClick={()=>reorder(i,1)}>↓</Button>
        <Button type="button" variant="ghost" disabled={stages.length<=2} onClick={()=>remove(s.id)}>Убрать</Button>
      </div>
      <fieldset className="flex flex-wrap gap-3"><legend className="mb-1 text-sm font-medium">Разрешить переход в</legend>
        {stages.filter(other=>other.id!==s.id).map(other=><label key={other.id} className="flex items-center gap-1.5 text-sm">
          <input type="checkbox" checked={s.next.includes(other.id)} onChange={e=>update(s.id,{next:e.target.checked?[...s.next,other.id]:s.next.filter(id=>id!==other.id)})}/>{other.name}
        </label>)}
      </fieldset>
    </fieldset>)}
    <Button type="button" variant="outline" disabled={stages.length>=32} onClick={()=>setStages([...stages,{id:crypto.randomUUID(),name:"Новый этап",color:"blue",next:[]}])}>Добавить колонку</Button>
    <div className="flex gap-2"><Button disabled={busy}>Опубликовать настройки</Button><Button type="button" variant="ghost" disabled={busy} onClick={cancel}>Отмена</Button></div>
  </form>;
}
