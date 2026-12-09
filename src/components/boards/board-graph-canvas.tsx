import { useState, useRef } from "react";
import type { PointerEvent as ReactPointerEvent } from "react";
import { Button } from "@/components/ui/button";
import type { ProcessGraph, ProcessTransition } from "@/lib/api/processes";

type Point={x:number;y:number};
const W=180,H=76;
const key=(e:ProcessTransition)=>e.from_stage_id+":"+e.to_stage_id;
export function BoardGraphCanvas({graph,onChange,readOnly}:{graph:ProcessGraph;onChange:(g:ProcessGraph)=>void;readOnly:boolean}){
 const [positions,setPositions]=useState<Record<string,Point>>({});
 const [source,setSource]=useState<string|null>(null);
 const [selected,setSelected]=useState<string|null>(null);
 const [zoom,setZoom]=useState(1);
 const drag=useRef<{id:string;start:Point;origin:Point}|null>(null);
 const surface=useRef<SVGSVGElement>(null);
 const pos=(id:string):Point=>positions[id]??{x:28+(Math.max(0,graph.stages.findIndex(s=>s.id===id))%4)*240,y:28+Math.floor(Math.max(0,graph.stages.findIndex(s=>s.id===id))/4)*150};
 const width=Math.max(1000,...graph.stages.map(s=>pos(s.id).x+W+40));
 const height=Math.max(340,...graph.stages.map(s=>pos(s.id).y+H+40));
 function point(e:ReactPointerEvent):Point{const svg=surface.current;const matrix=svg?.getScreenCTM();if(!svg||!matrix)return{x:0,y:0};const p=svg.createSVGPoint();p.x=e.clientX;p.y=e.clientY;const r=p.matrixTransform(matrix.inverse());return{x:r.x,y:r.y};}
 function connect(id:string){
  if(readOnly)return;
  if(!source){if(!graph.stages.find(s=>s.id===id)?.is_terminal)setSource(id);return;}
  if(source===id){setSource(null);return;}
  if(!graph.stages.some(s=>s.id===source&&!s.is_terminal)||graph.transitions.some(e=>e.from_stage_id===source&&e.to_stage_id===id)){setSource(null);return;}
  const edge:ProcessTransition={from_stage_id:source,to_stage_id:id,require_description:false,require_participant:false,require_confirmation:false,allowed_roles:[],completion_mode:"none",completion_count:null};
  onChange({...graph,transitions:[...graph.transitions,edge]});setSelected(key(edge));setSource(null);
 }
 const edge=graph.transitions.find(e=>key(e)===selected);
 return <section className="space-y-3 rounded-lg border bg-card p-4">
  <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-semibold">Графическая схема доски</h2><div className="flex gap-2"><Button type="button" size="sm" variant="outline" onClick={()=>setZoom(z=>Math.max(.5,z-.1))}>−</Button><span className="self-center text-sm">{Math.round(zoom*100)}%</span><Button type="button" size="sm" variant="outline" onClick={()=>setZoom(z=>Math.min(1.5,z+.1))}>+</Button><Button type="button" size="sm" variant="outline" onClick={()=>{setPositions({});setZoom(1);}}>Авторасстановка</Button></div></div>
  <p className="text-sm text-muted-foreground">Перемещайте узлы за заголовок. Для перехода выберите «Связать» на исходной колонке, затем на целевой. Связи направленные; обратный переход создаётся отдельно. Новые связи не получают разрешений автоматически.</p>
  {!readOnly&&<div className="flex flex-wrap gap-2"><Button type="button" variant="outline" disabled={graph.stages.length>=32} onClick={()=>onChange({...graph,stages:[...graph.stages,{id:crypto.randomUUID(),name:"Новая колонка",is_initial:!graph.stages.length,is_terminal:false,responsible_required:false}]})}>Добавить колонку</Button>{source&&<Button type="button" variant="outline" onClick={()=>setSource(null)}>Отменить связь</Button>}</div>}
  {source&&<p role="status" className="text-sm">Источник: {graph.stages.find(s=>s.id===source)?.name}. Выберите целевую колонку.</p>}
  <div className="max-h-[650px] overflow-auto rounded-md border bg-muted/20">
   <svg ref={surface} width={width*zoom} height={height*zoom} viewBox={`0 0 ${width} ${height}`} onPointerMove={e=>{const d=drag.current;if(!d)return;const p=point(e);setPositions(old=>({...old,[d.id]:{x:Math.max(0,Math.min(4000,d.origin.x+p.x-d.start.x)),y:Math.max(0,Math.min(4000,d.origin.y+p.y-d.start.y))}}));}} onPointerUp={()=>{drag.current=null;}} onPointerCancel={()=>{drag.current=null;}}>
    <defs><marker id="board-graph-arrow" markerWidth="8" markerHeight="8" refX="7" refY="3" orient="auto"><path d="M0 0 L7 3 L0 6 Z" fill="currentColor"/></marker><pattern id="board-graph-grid" width="20" height="20" patternUnits="userSpaceOnUse"><circle cx="2" cy="2" r="1" fill="currentColor" opacity=".12"/></pattern></defs>
    <rect width={width} height={height} fill="url(#board-graph-grid)"/>
    {graph.transitions.map(e=>{const a=pos(e.from_stage_id),b=pos(e.to_stage_id);const reverse=b.x<a.x;const ax=a.x+(reverse?0:W),bx=b.x+(reverse?W:0);const ay=a.y+H/2,by=b.y+H/2;const d=`M ${ax} ${ay} C ${ax+(reverse?-65:65)} ${ay}, ${bx+(reverse?65:-65)} ${by}, ${bx} ${by}`;return <g key={key(e)} onClick={()=>setSelected(key(e))} className="cursor-pointer"><path d={d} fill="none" stroke="transparent" strokeWidth="18"/><path d={d} fill="none" stroke={selected===key(e)?"#2563eb":"currentColor"} strokeWidth={selected===key(e)?3:1.5} markerEnd="url(#board-graph-arrow)" opacity=".8"/></g>;})}
    {graph.stages.map(s=>{const p=pos(s.id);return <g key={s.id} transform={`translate(${p.x},${p.y})`}><rect width={W} height={H} rx="8" className="fill-card" stroke={source===s.id?"#2563eb":"currentColor"} strokeOpacity=".6"/><rect width={W} height="35" rx="8" fill="currentColor" opacity=".06" className={readOnly?"":"cursor-grab"} onPointerDown={e=>{if(readOnly)return;e.currentTarget.setPointerCapture(e.pointerId);drag.current={id:s.id,start:point(e),origin:p};}}/><text x="10" y="23" fontSize="12" fontWeight="600" fill="currentColor" pointerEvents="none">{s.name.length>23?s.name.slice(0,22)+"…":s.name}</text><text x="10" y="48" fontSize="11" fill="currentColor">{s.is_initial?"Начальная":s.is_terminal?"Завершающая":"Рабочая колонка"}</text>{!readOnly&&(source!==null||!s.is_terminal)&&<g role="button" tabIndex={0} aria-label={"Связать "+s.name} onClick={()=>connect(s.id)} onKeyDown={e=>{if(e.key==="Enter"||e.key===" "){e.preventDefault();connect(s.id);}}} className="cursor-pointer"><rect x="106" y="50" width="65" height="21" rx="4" fill="#2563eb" opacity=".15"/><text x="138" y="64" fontSize="10" textAnchor="middle" fill="currentColor">Связать</text></g>}</g>;})}
   </svg>
  </div>
  {edge&&<div className="flex flex-wrap items-center gap-2 text-sm"><span>{graph.stages.find(s=>s.id===edge.from_stage_id)?.name} → {graph.stages.find(s=>s.id===edge.to_stage_id)?.name}</span>{!readOnly&&<Button type="button" size="sm" variant="outline" onClick={()=>{onChange({...graph,transitions:graph.transitions.filter(e=>key(e)!==selected)});setSelected(null);}}>Удалить связь</Button>}<span className="text-muted-foreground">Условия и роли связи — в редакторе переходов ниже.</span></div>}
 </section>;
}
