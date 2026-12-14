import {useEffect,useRef,useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {TransitionAccessGraph} from "@/components/boards/transition-access-graph";
import {ErrorState,LoadingState} from "@/components/common";
import {BOARD_SCOPE_LABELS,getAclDetail,saveAclDetail,type BoardAclSnapshot,type BoardScope,type VersionRules,type AclDetail,type AclProfile,type FieldRule} from "@/lib/api/personal-permissions";

const selectClass="rounded-md border bg-background p-2 text-sm";
function RuleChoice({label,value,inherited,disabled,onChange}:{label:string;value:boolean|undefined;inherited:boolean|undefined;disabled:boolean;onChange:(v:boolean|undefined)=>void}){
 return <select aria-label={label} className={selectClass} value={value===undefined?"inherit":value?"allow":"deny"} disabled={disabled} onChange={e=>onChange(e.target.value==="inherit"?undefined:e.target.value==="allow")}><option value="inherit">Не задано{inherited===undefined?"":inherited?" (шаблон: да)":" (шаблон: нет)"}</option><option value="allow">Разрешить</option><option value="deny">Запретить</option></select>;
}
export function BoardStageAccess({boardId,userId,profile,operations,disabled,onSaved,onClose,onBusy}:{boardId:string;userId:string;profile:AclProfile;operations:BoardAclSnapshot["operations"];disabled:boolean;onSaved:()=>void|Promise<void>;onClose:()=>void;onBusy?:((busy:boolean)=>void)|undefined}){
 const [version,setVersion]=useState("");
 const [editing,setEditing]=useState(false);
 const key=["crm-board-acl-detail",userId,boardId,profile.id,version];
 const query=useQuery({queryKey:key,queryFn:()=>getAclDetail(boardId,profile.id,version||null),retry:false,staleTime:0,refetchOnWindowFocus:false});
 useEffect(()=>{if(!version&&query.data?.versions[0])setVersion(query.data.versions[0].id);},[version,query.data]);
 return <section className="space-y-3 rounded-lg border p-4">
  <div className="flex flex-wrap items-center justify-between gap-2"><h4 className="font-semibold">Колонки, поля и переходы</h4><Button size="sm" variant="outline" disabled={disabled||editing} onClick={onClose}>Закрыть</Button></div>
  <p className="text-sm text-muted-foreground">Настройте права для текущей структуры доски. Для ранее созданных заявок сохранены отдельные правила. Общие правила и шаблон применяются после явного сохранения.</p>
  {query.isPending?<LoadingState/>:query.isError?<ErrorState error={query.error} onRetry={()=>{setVersion("");void query.refetch();}}/>:<>
   <label className="block text-sm">Какие заявки<select className={"mt-1 block w-full "+selectClass} value={version} disabled={disabled||query.isFetching||editing} onChange={e=>setVersion(e.target.value)}><option value="">Выберите группу заявок</option>{query.data.versions.map((v,i)=><option key={v.id} value={v.id}>{v.current===true||(v.current===undefined&&i===0)?"Текущая структура доски":"Ранее созданные заявки"+(v.effective_from?" · с "+new Date(v.effective_from).toLocaleString("ru-RU"):" · "+i)}</option>)}</select></label>
   {!query.data.versions.length&&<p className="text-sm text-muted-foreground">В доске нет доступных колонок.</p>}
   {version&&<VersionEditor key={version+":"+query.data.configuration_revision} boardId={boardId} userId={userId} profileId={profile.id} version={version} data={query.data} operations={operations} disabled={disabled||query.isFetching} onSaved={onSaved} onBusy={v=>{setEditing(v);onBusy?.(v);}}/>}
  </>}
 </section>;
}
function VersionEditor({boardId,userId,profileId,version,data,operations,disabled,onSaved,onBusy}:{boardId:string;userId:string;profileId:string;version:string;data:AclDetail;operations:BoardAclSnapshot["operations"];disabled:boolean;onSaved:()=>void|Promise<void>;onBusy:(v:boolean)=>void}){
 const client=useQueryClient();
 const mapped=new Set(data.stages.map(s=>s.id)),fieldKeys=new Set(data.field_definitions.map(f=>f.key)),edgeKeys=new Set(data.edges.map(e=>e.from_stage_id+":"+e.to_stage_id));
 const [rules,setRules]=useState<VersionRules>(()=>({stage_rules:data.rules.stage_rules.filter(r=>mapped.has(r.stage_id)),fields:data.rules.fields.filter(r=>mapped.has(r.stage_id)&&fieldKeys.has(r.field_key)),transitions:data.rules.transitions.filter(r=>edgeKeys.has(r.from_stage_id+":"+r.to_stage_id))}));
 const [stage,setStage]=useState(data.stages[0]?.id??"");
 const [tab,setTab]=useState<"actions"|"fields"|"edges">("actions");
 const [busy,setBusy]=useState(false),[error,setError]=useState("");
 const running=useRef(false);
 const locked=disabled||busy;
 const changed=JSON.stringify(rules)!==JSON.stringify(data.rules)||!data.configured;
 async function save(){
  if(locked||running.current||!changed)return;
  running.current=true;setBusy(true);onBusy(true);setError("");
  try{await saveAclDetail(boardId,profileId,version,data.configuration_revision,rules);await onSaved();await client.invalidateQueries({queryKey:["crm-board-acl-detail",userId,boardId,profileId]});}
  catch(e){setError(e instanceof Error?e.message:"Не удалось сохранить правила. Обновите настройки.");}
  finally{running.current=false;setBusy(false);onBusy(false);}
 }
 function stageRule(operation:string,scope:BoardScope,value:boolean|undefined){setRules(old=>({...old,stage_rules:[...old.stage_rules.filter(r=>r.stage_id!==stage||r.operation!==operation||r.scope!==scope),...(value===undefined?[]:[{stage_id:stage,operation,scope,allowed:value}])]}));}
 function fieldRule(field_key:string,value:string){setRules(old=>({...old,fields:[...old.fields.filter(f=>f.stage_id!==stage||f.field_key!==field_key),...(value==="inherit"?[]:[{stage_id:stage,field_key,access:value as FieldRule["access"]}])]}));}
 function edgeRule(from_stage_id:string,to_stage_id:string,value:boolean|undefined){setRules(old=>({...old,transitions:[...old.transitions.filter(t=>t.from_stage_id!==from_stage_id||t.to_stage_id!==to_stage_id),...(value===undefined?[]:[{from_stage_id,to_stage_id,allowed:value}])]}));}
 return <div className="space-y-3">
  <div className="flex flex-wrap gap-2">{([["actions","Действия"],["fields","Поля"],["edges","Переходы"]] as const).map(([id,label])=><Button key={id} size="sm" variant={tab===id?"default":"outline"} aria-pressed={tab===id} disabled={locked} onClick={()=>setTab(id)}>{label}</Button>)}</div>
  {tab!=="edges"&&<label className="block text-sm">Колонка<select className={"ml-2 "+selectClass} value={stage} disabled={locked} onChange={e=>setStage(e.target.value)}>{data.stages.map(s=><option key={s.id} value={s.id}>{s.name}</option>)}</select></label>}
  {tab==="actions"&&<div className="overflow-x-auto"><table className="w-full min-w-[650px] text-sm"><thead><tr><th className="p-2 text-left">Действие</th>{(Object.keys(BOARD_SCOPE_LABELS) as BoardScope[]).map(s=><th key={s} className="p-2 text-left">{BOARD_SCOPE_LABELS[s]}</th>)}</tr></thead><tbody>
   {operations.filter(o=>o.key!=="board.view"&&o.key!=="tasks.create").map(o=><tr key={o.key} className="border-t"><th className="p-2 text-left font-normal">{o.label}</th>{(Object.keys(BOARD_SCOPE_LABELS) as BoardScope[]).map(s=><td className="p-1" key={s}>{o.scopes.includes(s)?<RuleChoice label={o.label+" — "+BOARD_SCOPE_LABELS[s]} value={rules.stage_rules.find(r=>r.stage_id===stage&&r.operation===o.key&&r.scope===s)?.allowed} inherited={data.inherited.stage_rules.find(r=>r.stage_id===stage&&r.operation===o.key&&r.scope===s)?.allowed} disabled={locked} onChange={v=>stageRule(o.key,s,v)}/>: "—"}</td>)}</tr>)}
  </tbody></table></div>}
  {tab==="fields"&&<div className="space-y-2">{!data.field_definitions.length&&<p className="text-sm text-muted-foreground">Нет дополнительных полей.</p>}{data.field_definitions.map(f=><label key={f.key} className="flex flex-wrap items-center justify-between gap-2 border-b py-2 text-sm"><span>{f.label} <span className="text-xs text-muted-foreground">{f.key}</span></span><select className={selectClass} disabled={locked} value={rules.fields.find(r=>r.stage_id===stage&&r.field_key===f.key)?.access??"inherit"} onChange={e=>fieldRule(f.key,e.target.value)}><option value="inherit">Не задано{data.inherited.fields.find(r=>r.stage_id===stage&&r.field_key===f.key)? " (шаблон)":""}</option><option value="hidden">Скрыто</option><option value="read">Чтение</option><option value="edit">Редактирование</option></select></label>)}</div>}
  {tab==="edges"&&<TransitionAccessGraph stages={data.stages} edges={data.edges} rules={rules.transitions} inherited={data.inherited.transitions} disabled={locked} onChange={edgeRule}/>}
  {!data.configured&&<p className="text-sm text-muted-foreground">{data.inherited_configured?"Права настроены в активном шаблоне. Можно отдельно подтвердить личную конфигурацию.":"Права ещё не настроены. Сохраните настройки, даже если все правила наследуются или не заданы."}</p>}
  {error&&<div className="flex flex-wrap items-center gap-2"><p role="alert" className="text-sm text-destructive">{error}</p><Button variant="outline" disabled={locked} onClick={()=>void client.invalidateQueries({queryKey:["crm-board-acl-detail",userId,boardId,profileId]})}>Обновить правила</Button></div>}
  <Button disabled={locked||!changed} onClick={()=>void save()}>Сохранить права</Button>
 </div>;
}
