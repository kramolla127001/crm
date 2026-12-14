import {useRef,useState} from "react";
import {useQuery} from "@tanstack/react-query";
import {Button} from "@/components/ui/button";
import {Input} from "@/components/ui/input";
import {PageHeader,LoadingState,ErrorState} from "@/components/common";
import {AnalyticsPolicyEditor} from "@/components/processes/analytics-policy-editor";
import {pruneAnalyticsPolicy} from "@/lib/analytics-policy";
import {FormLayoutEditor} from "@/components/processes/form-layout-editor";
import {ProcessFieldsEditor} from "@/components/processes/process-fields-editor";
import {ProcessGraphEditor} from "@/components/processes/process-graph-editor";
import {LocalApiError} from "@/lib/local-client";
import {createUnifiedBoard,updateUnifiedBoard,getUnifiedBoardConfiguration,graphProblems,removeProcessStage,transitionFieldConditions,pruneFormLayout,type ProcessGraph,type ProcessStage,type UnifiedBoardConfiguration} from "@/lib/api/processes";

type Props={userId:string;boardId:string|null;revision:string;onClose:()=>void;onSaved:(id:string,review:boolean)=>void};
function column(name:string):ProcessStage{return {id:crypto.randomUUID(),name,is_initial:false,is_terminal:false,responsible_required:false};}
function linear(graph:ProcessGraph,stages:ProcessStage[]):ProcessGraph{
 const next=stages.map((s,i)=>({...s,is_initial:i===0,is_terminal:i===stages.length-1,responsible_required:i===stages.length-1?false:s.responsible_required??false}));
 return {...graph,stages:next,transitions:next.slice(0,-1).map((s,i)=>({from_stage_id:s.id,to_stage_id:next[i+1]!.id,require_description:false,require_participant:false,require_confirmation:false,allowed_roles:[],completion_mode:"none",completion_count:null,required_field_keys:[],field_conditions:[],field_condition_groups:[]})),analytics_policy:pruneAnalyticsPolicy(graph.analytics_policy??{},next)};
}
function initialGraph():ProcessGraph{return linear({stages:[],transitions:[],fields:[],form_layout:{},analytics_policy:{}},[column("Новая"),column("Завершена")]);}
function snapshot(s:UnifiedBoardConfiguration):ProcessGraph{return {stages:s.graph.stages,transitions:s.graph.transitions,fields:s.graph.fields??[],form_layout:s.graph.form_layout??{},analytics_policy:s.graph.analytics_policy??{}};}
export function PrimaryBoardDesigner(props:Props){
 const query=useQuery({queryKey:["unified-board-configuration",props.userId,props.boardId],queryFn:()=>getUnifiedBoardConfiguration(props.boardId!),enabled:props.boardId!==null,retry:false,staleTime:0,gcTime:0,refetchOnWindowFocus:false,refetchOnReconnect:false});
 if(props.boardId&&(query.isPending||(query.isFetching&&!query.data)))return <LoadingState/>;
 if(props.boardId&&query.isError)return <div className="space-y-3"><Button variant="outline" onClick={props.onClose}>К доскам</Button><ErrorState error={query.error} onRetry={()=>query.refetch()}/></div>;
 if(props.boardId&&(!query.data?.board||query.data.board.id!==props.boardId||!query.data.graph||typeof query.data.configuration_revision!=="string"))return <div role="alert" className="space-y-2"><p>Сервер не подтвердил настройки доски.</p><Button variant="outline" onClick={props.onClose}>К доскам</Button></div>;
 return <Editor key={props.boardId??"new"} {...props} configuration={query.data}/>;
}
function Editor({boardId,revision,onClose,onSaved,configuration}:Props&{configuration?:UnifiedBoardConfiguration|undefined}){
 const [expectedRevision]=useState(configuration?.configuration_revision??revision);
 const [name,setName]=useState(configuration?.board.name??"");
 const [active,setActive]=useState(configuration?.board.active??true);
 const [graph,setGraph]=useState<ProcessGraph>(()=>configuration?snapshot(configuration):initialGraph());
 const [custom,setCustom]=useState(!!configuration);
 const [advanced,setAdvanced]=useState(false);
 const [busy,setBusy]=useState(false);
 const [error,setError]=useState("");
 const [blocked,setBlocked]=useState(false);
 const running=useRef(false);
 const pending=useRef<{operation_id:string;name:string;graph:ProcessGraph;active:boolean}|null>(null);
 const [uncertain,setUncertain]=useState(false);
 const stale=(configuration?.configuration_revision??revision)!==expectedRevision;
 const locked=busy||blocked||uncertain||stale;
 const problems=graphProblems(graph).map(p=>p.replace("от 2 до 32 этапов","от 2 до 24 колонок").replace("завершающий этап","завершающую колонку").replace("начальный этап","начальную колонку").replace("названия этапов","названия колонок").replace("конечного этапа","конечной колонки").replace("Не все этапы","Не все колонки").replace("Не из всех этапов можно завершить процесс","Не из всех колонок можно завершить заявку"));
 if(graph.stages.length>24)problems.push("Не более 24 колонок.");
 if(new Set(graph.stages.map(s=>s.name.trim().toLowerCase())).size!==graph.stages.length)problems.push("Названия колонок должны быть уникальными.");
 function stages(next:ProcessStage[]){setGraph(old=>custom?{...old,stages:next}:linear(old,next));}
 function move(i:number,delta:number){const next=[...graph.stages];const j=i+delta;if(j<0||j>=next.length)return;[next[i],next[j]]=[next[j]!,next[i]!];stages(next);}
 function remove(id:string){if(boardId&&!window.confirm("Убрать колонку? Сервер проверит, что действующие заявки и их переходы не пострадают."))return;setGraph(old=>{const next=removeProcessStage(old,id);return custom?next:linear(next,next.stages);});}
 function close(){if(busy)return;if(uncertain&&!window.confirm("Результат сохранения неизвестен. Проверьте список досок перед повторным созданием. Выйти?"))return;if(!uncertain&&!window.confirm("Закрыть настройки без сохранения?"))return;onClose();}
 async function save(){
  if(running.current||blocked||stale||(!uncertain&&(!name.trim()||problems.length)))return;
  if(!pending.current){
   if(boardId&&configuration&&JSON.stringify(graph)!==JSON.stringify(snapshot(configuration))&&!window.confirm("Сохранить изменения структуры? Новые заявки будут использовать обновлённые правила. Проверьте права сотрудников после сохранения."))return;
   pending.current={operation_id:crypto.randomUUID(),name:name.trim(),graph:{...graph,stages:graph.stages.map(s=>({...s,name:s.name.trim()}))},active};
  }
  const command=pending.current;running.current=true;setBusy(true);setError("");
  try{
   const common={configuration_revision:expectedRevision,operation_id:command.operation_id,name:command.name,graph:command.graph};
   if(boardId){const saved=await updateUnifiedBoard({...common,board_id:boardId,active:command.active});onSaved(saved.id,saved.access_review_required);}
   else{const saved=await createUnifiedBoard(common);onSaved(saved.id,false);}
  }catch(e){
   setError(e instanceof Error?e.message:"Не удалось сохранить доску.");
   if(e instanceof LocalApiError&&e.status>=400&&e.status<500){
    pending.current=null;setUncertain(false);if(e.status===409)setBlocked(true);
   }else setUncertain(true);
  }finally{running.current=false;setBusy(false);}
 }
 return <div className="space-y-5">
  <div className="flex flex-wrap items-center justify-between gap-2"><PageHeader title={boardId?"Настройки доски":"Создать доску"}/><Button variant="outline" disabled={busy} onClick={close}>К доскам</Button></div>
  {error&&<p role="alert" className="rounded-md border border-destructive/50 p-3 text-sm text-destructive">{error}</p>}
  {(blocked||stale)&&<p role="alert" className="text-sm">Настройки изменились или операция недоступна. Закройте редактор и откройте доску заново.</p>}
  {uncertain&&<p role="alert" className="text-sm">Ответ не получен. Повтор сохранения использует тот же ключ операции и не создаёт дубликат.</p>}
  <section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">1. Название доски</h2>
   <Input aria-label="Название доски" value={name} onChange={e=>setName(e.target.value)} maxLength={120} placeholder="Например, Продажи" disabled={locked}/>
   {boardId&&<label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={active} disabled={locked} onChange={e=>setActive(e.target.checked)}/>Доска активна</label>}
  </section>
  <section className="space-y-3 rounded-lg border bg-card p-4">
   <h2 className="font-semibold">2. Колонки и порядок работы</h2>
   <p className="text-sm text-muted-foreground">Колонки определяют жизненный цикл заявки. По умолчанию движение последовательное, от первой до последней.</p>
   {graph.stages.map((s,i)=><div key={s.id} className="flex flex-wrap items-center gap-2"><span className="w-6 text-sm text-muted-foreground">{i+1}.</span><Input aria-label={"Название колонки "+(i+1)} className="min-w-40 flex-1" value={s.name} maxLength={120} disabled={locked} onChange={e=>setGraph(old=>({...old,stages:old.stages.map(x=>x.id===s.id?{...x,name:e.target.value}:x)}))}/><Button variant="outline" size="sm" aria-label={"Поднять колонку "+(i+1)} disabled={locked||i===0} onClick={()=>move(i,-1)}>↑</Button><Button variant="outline" size="sm" aria-label={"Опустить колонку "+(i+1)} disabled={locked||i===graph.stages.length-1} onClick={()=>move(i,1)}>↓</Button><Button variant="outline" size="sm" aria-label={"Убрать колонку "+(i+1)} disabled={locked||graph.stages.length<=2} onClick={()=>remove(s.id)}>Убрать</Button></div>)}
   <Button variant="outline" disabled={locked||graph.stages.length>=24} onClick={()=>stages([...graph.stages.slice(0,-1),column(""),...graph.stages.slice(-1)])}>Добавить колонку</Button>
   {custom&&<Button variant="outline" disabled={locked} onClick={()=>{if(window.confirm("Заменить текущие переходы последовательными? Условия существующих переходов будут сброшены для новых заявок.")){setGraph(old=>linear(old,old.stages));setCustom(false);}}}>Настроить последовательные переходы</Button>}
  </section>
  <section className="space-y-3 rounded-lg border bg-card p-4">
   <Button variant="outline" onClick={()=>{setAdvanced(!advanced);if(!advanced)setCustom(true);}}>{advanced?"Скрыть дополнительные настройки":"Переходы, поля и дополнительные настройки"}</Button>
   {advanced&&<>
    <ProcessGraphEditor graph={graph} roles={[]} readOnly={locked} onChange={g=>setGraph({...g,analytics_policy:pruneAnalyticsPolicy(g.analytics_policy??{},g.stages)})}/>
    <ProcessFieldsEditor fields={graph.fields??[]} stages={graph.stages} roles={[]} readOnly={locked} onChange={fields=>{
     if(graph.transitions.some(e=>transitionFieldConditions(e).some(c=>!fields.some(f=>f.key===c.field_key)))){setError("Сначала удалите условия переходов, использующие это поле.");return;}
     if(graph.transitions.some(e=>(e.required_field_keys??[]).some(k=>!fields.some(f=>f.key===k)))&&!window.confirm("Убрать удалённое поле из обязательных условий?"))return;
     setGraph(old=>({...old,fields,form_layout:pruneFormLayout(old.form_layout??{},fields),transitions:old.transitions.map(e=>({...e,required_field_keys:(e.required_field_keys??[]).filter(k=>fields.some(f=>f.key===k))}))}));
    }}/>
    <FormLayoutEditor layout={graph.form_layout??{}} fields={graph.fields??[]} roles={[]} stages={graph.stages} readOnly={locked} onChange={form_layout=>setGraph(old=>({...old,form_layout}))}/>
    <AnalyticsPolicyEditor policy={graph.analytics_policy??{}} stages={graph.stages} readOnly={locked} onChange={analytics_policy=>setGraph(old=>({...old,analytics_policy}))}/>
   </>}
  </section>
  <section className="space-y-2 rounded-lg border bg-card p-4"><h2 className="font-semibold">3. Представления и доступ</h2><p className="text-sm text-muted-foreground">После сохранения настройте порядок и видимость колонок, представления для сотрудников и права. Представление не предоставляет доступ. Изменения логики требуют проверки разрешений; существующие заявки сохраняют свою историю.</p></section>
  {problems.length>0&&<div role="status" className="space-y-1 text-sm text-muted-foreground">{problems.map(p=><p key={p}>{p}</p>)}</div>}
  <Button disabled={busy||blocked||stale||(!uncertain&&(!name.trim()||problems.length>0))} onClick={()=>void save()}>{busy?"Сохранение…":uncertain?"Повторить сохранение":"Сохранить доску и перейти к представлениям"}</Button>
 </div>;
}
