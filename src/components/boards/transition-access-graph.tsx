import {useId,useState} from "react";
import type {AclDetail,TransitionRule} from "@/lib/api/personal-permissions";
type Props={stages:AclDetail["stages"];edges:AclDetail["edges"];rules:TransitionRule[];inherited:TransitionRule[];disabled:boolean;onChange:(from:string,to:string,value:boolean|undefined)=>void};
export function TransitionAccessGraph({stages,edges,rules,inherited,disabled,onChange}:Props){
 const [source,setSource]=useState("");
 const [selected,setSelected]=useState("");
 const marker=useId().replaceAll(":","_");
 const from=stages.find(s=>s.id===source)??stages[0];
 const outgoing=edges.filter(e=>e.from_stage_id===from?.id);
 const edge=outgoing.find(e=>e.to_stage_id===selected)??outgoing[0];
 const own=(to:string)=>rules.find(r=>r.from_stage_id===from?.id&&r.to_stage_id===to)?.allowed;
 const base=(to:string)=>inherited.find(r=>r.from_stage_id===from?.id&&r.to_stage_id===to)?.allowed;
 const effective=(to:string)=>own(to)??base(to)??false;
 const status=(to:string)=>own(to)===undefined?(base(to)===undefined?"Не задано":"Шаблон: "+(base(to)?"разрешено":"запрещено")):own(to)?"Разрешено":"Запрещено";
 const height=Math.max(132,36+outgoing.length*64);
 const center=height/2;
 const clip=(s:string)=>s.length>23?s.slice(0,22)+"…":s;
 if(!from)return <p className="text-sm text-muted-foreground">Нет этапов для настройки.</p>;
 return <div className="space-y-3">
  <label className="block text-sm">Исходный этап<select className="mt-1 block w-full rounded-md border bg-background p-2" value={from.id} disabled={disabled} onChange={e=>{setSource(e.target.value);setSelected("");}}>{stages.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select></label>
  <p className="text-xs text-muted-foreground">Выберите связь на схеме или в списке. Сплошная линия — разрешение связи, пунктирная — запрет или отсутствие правила. Для выполнения перехода также необходимы права операции и соблюдение условий процесса.</p>
  {!outgoing.length?<p className="rounded-md border p-3 text-sm text-muted-foreground">Из этого этапа нет переходов на отображаемые этапы.</p>:<>
   <div className="max-h-[480px] overflow-auto rounded-md border bg-background">
    <svg viewBox={`0 0 640 ${height}`} className="block min-w-[560px] w-full" aria-label="Граф исходящих переходов">
     <defs><marker id={marker} markerWidth="8" markerHeight="8" refX="7" refY="4" orient="auto" markerUnits="userSpaceOnUse"><path d="M0 0 L8 4 L0 8 Z" fill="currentColor"/></marker></defs>
     <rect x="16" y={center-27} width="190" height="54" rx="8" className="fill-card stroke-border"/>
     <text x="28" y={center+4} className="fill-foreground text-xs"><title>{from.name}</title>{clip(from.name)}</text>
     {outgoing.map((e,i)=>{const y=50+i*64;const active=edge?.to_stage_id===e.to_stage_id;const allowed=effective(e.to_stage_id);const path=`M206 ${center} C290 ${center} 290 ${y} 378 ${y}`;return <g key={e.to_stage_id} role="button" aria-label={e.from_name+" → "+e.to_name+" — "+status(e.to_stage_id)} aria-pressed={active} tabIndex={disabled?-1:0} onClick={()=>{if(!disabled)setSelected(e.to_stage_id);}} onKeyDown={ev=>{if(!disabled&&(ev.key==="Enter"||ev.key===" ")){ev.preventDefault();setSelected(e.to_stage_id);}}} className={disabled?"":"cursor-pointer"}>
       <path d={path} fill="none" stroke="transparent" strokeWidth="16"/>
       <path d={path} fill="none" stroke="currentColor" strokeWidth={active?3:1.6} strokeDasharray={allowed?undefined:"5 5"} markerEnd={`url(#${marker})`} className={allowed?"text-primary":"text-muted-foreground"}/>
       <rect x="386" y={y-25} width="238" height="50" rx="8" className={active?"fill-accent stroke-primary":"fill-card stroke-border"}/>
       <text x="398" y={y-3} className="fill-foreground text-xs"><title>{e.to_name}</title>{clip(e.to_name)}</text>
       <text x="398" y={y+14} className="fill-muted-foreground text-[10px]">{status(e.to_stage_id)}</text>
      </g>;})}
    </svg>
   </div>
   {edge&&<div className="rounded-md border p-3 space-y-2"><p className="text-sm font-medium">{edge.from_name} → {edge.to_name}</p><label className="block text-sm">Правило связи<select className="mt-1 block w-full rounded-md border bg-background p-2" disabled={disabled} value={own(edge.to_stage_id)===undefined?"inherit":own(edge.to_stage_id)?"allow":"deny"} onChange={e=>onChange(edge.from_stage_id,edge.to_stage_id,e.target.value==="inherit"?undefined:e.target.value==="allow")}><option value="inherit">Не задано / наследовать</option><option value="allow">Разрешить</option><option value="deny">Запретить</option></select></label><p className="text-xs text-muted-foreground">Итоговое правило связи: {effective(edge.to_stage_id)?"разрешено":"запрещено"}. {status(edge.to_stage_id)}.</p></div>}
   <div className="flex flex-wrap gap-2">{outgoing.map(e=><button type="button" key={e.to_stage_id} aria-pressed={edge?.to_stage_id===e.to_stage_id} disabled={disabled} onClick={()=>setSelected(e.to_stage_id)} className={"rounded-md border px-3 py-2 text-sm "+(edge?.to_stage_id===e.to_stage_id?"border-primary bg-accent":"")}>{e.to_name} · {status(e.to_stage_id)}</button>)}</div>
  </>}
 </div>;
}
