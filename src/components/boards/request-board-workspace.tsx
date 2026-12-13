import {requestAccessRefresh} from "@/lib/request-access-refresh";
import { useEffect, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Plus,RefreshCw,SlidersHorizontal,Inbox } from "lucide-react";
import { LoadingState, ErrorState } from "@/components/common";
import { BoardCardMove } from "@/components/boards/board-card-move";
import type { TaskListView } from "@/lib/task-view-preference";
import type { RequestRow } from "@/lib/api/requests";
import { BoardSavedViews } from "@/components/boards/board-saved-views";
import { BoardWipStatus } from "@/components/boards/board-wip-settings";
import { getBoardWipWarnings,type BoardWipWarning } from "@/lib/api/wip";
import { LocalApiError } from "@/lib/local-client";
import { applyBoardColumnLayout,defaultColumnLayout,getEffectiveBoardView,normalizeBoardGrouping,type BoardGrouping,type BoardColumnLayout,directBoardDrop,getBoardMoveOptions,moveBoardCard,type BoardMoveOptions,type BoardMoveSource,listActiveBoards,resolveActiveBoard, getBoard, listFilteredBoardCards, getBoardDisplay, defaultBoardFilters, type BoardFilters, type CardField, type BoardColumn } from "@/lib/api/canonical-boards";

export function RequestBoardWorkspace({userId,onOpenRequest,onCreateRequest,view,allRequests,toolbar,disabled=false}:{userId:string;onOpenRequest:(id:string,boardId?:string)=>void;onCreateRequest:(board:{id:string;name:string;contexts:import("@/lib/api/canonical-boards").BoardCreationContext[]}|null)=>void;view:TaskListView;allRequests:React.ReactNode;toolbar:React.ReactNode;disabled?:boolean}) {
  const preferenceKey="crm.request-board:"+userId;
  const [preferred,setPreferred]=useState<string|null>(()=>{try{return window.localStorage.getItem(preferenceKey);}catch{return null;}});
  const [all,setAll]=useState(false);
  const client=useQueryClient();
  const list=useQuery({queryKey:["canonical-active-board-list",userId],queryFn:()=>listActiveBoards(),...requestAccessRefresh});
  const selected=resolveActiveBoard(list.data??[],preferred);
  useEffect(()=>{
    if(!list.isSuccess||list.isFetching)return;
    try{if(selected)window.localStorage.setItem(preferenceKey,selected);else window.localStorage.removeItem(preferenceKey);}catch{/* Optional preference. */}
    if(preferred!==selected)setPreferred(selected);
  },[list.isSuccess,list.isFetching,selected,preferred,preferenceKey]);
  async function refresh(){
    await list.refetch();
    await Promise.all(["canonical-board-view","canonical-board-display","canonical-board-cards","canonical-board-wip"].map(key=>client.invalidateQueries({queryKey:[key,userId]})));
  }
  const header=(action?:React.ReactNode)=><div className="flex flex-wrap items-center justify-between gap-2"><h1 className="text-xl font-semibold tracking-tight">Заявки</h1><div className="ml-auto flex flex-wrap items-center gap-2">{toolbar}{action}</div></div>;
  if(list.isError)return <div className="space-y-3">{header()}<ErrorState error={list.error} onRetry={()=>list.refetch()}/></div>;
  if(list.isPending)return <div className="space-y-3">{header()}<LoadingState/></div>;
  const boards=list.data;
  const controls=(locked=false)=><div className="ml-auto flex min-w-0 flex-wrap items-center gap-2">
    <Button size="icon" type="button" variant="outline" title="Обновить доски и карточки" aria-label="Обновить доски и карточки" className="h-9 w-9" disabled={disabled||locked||list.isFetching} onClick={()=>void refresh()}><RefreshCw className="size-4"/></Button>
    {!!selected&&<Button size="sm" type="button" variant={all?"default":"outline"} aria-pressed={all} disabled={disabled||locked||list.isFetching} onClick={()=>setAll(v=>!v)}>{all?"К доске":"Все заявки"}</Button>}
    {boards.length>1&&<select aria-label="Доступные доски" className="h-9 w-full max-w-60 sm:w-auto rounded-md border bg-background px-3 text-sm" value={selected??""} disabled={disabled||locked||list.isFetching} onChange={e=>{const id=e.target.value;if(boards.some(b=>b.id===id)){setPreferred(id);setAll(false);}}}>
      {boards.map(row=><option key={row.id} value={row.id}>{row.name}</option>)}
    </select>}
  </div>;
  return <div className="space-y-3">
    {(all||!selected)&&<div className="space-y-3">{header()}<div className="flex flex-wrap items-center gap-2"><span className="text-sm text-muted-foreground">{selected?"Общий список заявок":"Нет доступных активных досок"}</span>{controls()}</div>{allRequests}</div>}
    {selected&&<div hidden={all}><Board key={selected} userId={userId} boardId={selected} view={view} header={header} selector={locked=>all?null:controls(locked)} onOpenRequest={id=>onOpenRequest(id,selected)} onCreateRequest={onCreateRequest} disabled={disabled||all||list.isFetching}/></div>}
  </div>;
}

type MoveSelection={card:RequestRow;source:string;target:string|null};
type DragSession={source:BoardMoveSource;options?:BoardMoveOptions};

function Board({ userId, boardId,onOpenRequest,onCreateRequest,disabled,view,selector,header }: { userId: string; boardId: string;onOpenRequest:(id:string)=>void;onCreateRequest:(board:{id:string;name:string;contexts:import("@/lib/api/canonical-boards").BoardCreationContext[]}|null)=>void;disabled:boolean;view:TaskListView;selector:(locked?:boolean)=>React.ReactNode;header:(action?:React.ReactNode)=>React.ReactNode }) {
  const client=useQueryClient();
  const [moving,setMoving]=useState<MoveSelection|null>(null);
  const [dropping,setDropping]=useState(false);
  const directMoveRunning=useRef(false);
  const dragged=useRef<DragSession|null>(null);
  const [drag,setDrag]=useState<DragSession|null>(null);
  useEffect(()=>{if(!drag)return;const timer=window.setTimeout(()=>{dragged.current=null;setDrag(null);setHovered(null);},15000);return()=>window.clearTimeout(timer);},[drag]);
  const [hovered,setHovered]=useState<string|null>(null);
  function clearDrag(){dragged.current=null;setDrag(null);setHovered(null);}
  useEffect(()=>()=>{dragged.current=null;},[]);
  useEffect(()=>{if(view!=="kanban"||disabled){dragged.current=null;setDrag(null);setHovered(null);}},[view,disabled]);
  const [epoch,setEpoch]=useState(0);
  const [notice,setNotice]=useState("");
  const [filters,setFilters]=useState<BoardFilters>(defaultBoardFilters);
  const [search,setSearch]=useState("");
  const [terminal,setTerminal]=useState("all");
  const [grouping,setGrouping]=useState<BoardGrouping>("none");
  const [viewSource,setViewSource]=useState("Стандартный вид");
  const [columnLayout,setColumnLayout]=useState<BoardColumnLayout>(defaultColumnLayout);
  const [personalFields,setPersonalFields]=useState<CardField[]|null>(null);
  const initialViewApplied=useRef(false);
  const initialViews=useQuery({queryKey:["canonical-board-initial-view",userId,boardId],queryFn:()=>getEffectiveBoardView(boardId),retry:false,staleTime:0,gcTime:0});
  useEffect(()=>{
    if(initialViewApplied.current||(!initialViews.isSuccess&&!initialViews.isError))return;
    initialViewApplied.current=true;
    const preferred=initialViews.data?.view;
    if(!preferred)return;
    setGrouping(normalizeBoardGrouping(preferred.group_by));
    const source=initialViews.data?.source;
    setViewSource((source==="personal"?"Личное по умолчанию":source==="employee"?"Назначено сотруднику":source==="team"?"Назначено команде":source==="role"?"Назначено роли":"Стандартный вид")+" — "+preferred.name);
    const next={search:preferred.search,terminal:preferred.terminal};
    setSearch(next.search);setTerminal(next.terminal===null?"all":next.terminal?"done":"active");
    setPersonalFields(preferred.card_fields);setColumnLayout({column_order:preferred.column_order??[],hidden_columns:preferred.hidden_columns??[]});
    setFilters(next);setEpoch(v=>v+1);
  },[initialViews.isSuccess,initialViews.isError,initialViews.data]);
  const display=useQuery({queryKey:["canonical-board-display",userId,boardId],queryFn:()=>getBoardDisplay(boardId),...requestAccessRefresh});
  const wip=useQuery({queryKey:["canonical-board-wip",userId,boardId],queryFn:()=>getBoardWipWarnings(boardId),...requestAccessRefresh});
  function applyFilters(next:BoardFilters){clearDrag();setFilters(next);setEpoch(v=>v+1);}

  function openMove(card:RequestRow,source:string,target:string|null){
    if(disabled||moving||directMoveRunning.current||card.terminal)return;
    clearDrag();setNotice("");setMoving({card,source,target});
  }
  function startDrag(card:RequestRow,column:string){
    if(disabled||moving||directMoveRunning.current||card.terminal||view!=="kanban")return;
    const session:DragSession={source:{board_id:boardId,request_id:card.id,source_column_id:column,revision:card.revision}};
    dragged.current=session;setDrag(session);setHovered(null);
    // Fresh server projection for this exact revision, never trust cached or cross-board choices.
    void getBoardMoveOptions(session.source).then(options=>{
      if(dragged.current!==session)return;
      session.options=options;setDrag({...session});
    }).catch(()=>{if(dragged.current===session)clearDrag();});
  }
  async function dropOn(column:string){
    const session=dragged.current;
    const command=session?directBoardDrop(session.options,session.source,column):null;
    clearDrag();
    if(!command||disabled||moving||directMoveRunning.current||view!=="kanban")return;
    directMoveRunning.current=true;setDropping(true);setNotice("");
    try{const result=await moveBoardCard(command);if(result.id!==command.request_id||result.stage_id!==command.to_stage_id)throw Error("Unexpected board move receipt");}
    catch{/* Restore authoritative server state; never retry a mutation automatically. */
      try{await refresh("Перемещение не подтверждено. Данные обновлены; проверьте текущий этап.");}finally{directMoveRunning.current=false;setDropping(false);}return;
    }
    try{await refresh("Этап заявки изменён.");}finally{directMoveRunning.current=false;setDropping(false);}
  }
  async function refresh(message:string){
    setMoving(null);clearDrag();setNotice(message);setEpoch(v=>v+1);
    await Promise.all([
      ["canonical-board-view",userId,boardId],["canonical-board-cards",userId],["canonical-requests",userId],
      ["canonical-request-detail",userId],["canonical-history",userId],["canonical-participants",userId],
      ["canonical-wip-audit",userId],["canonical-board-wip",userId,boardId],
      ["canonical-request-fields",userId],["canonical-handoff-candidates",userId],["canonical-board-move-options",userId],
    ].map(queryKey=>client.invalidateQueries({queryKey})));
  }
  const board = useQuery({
    queryKey: ["canonical-board-view", userId, boardId],
    queryFn: () => getBoard(boardId),
    ...requestAccessRefresh,
    refetchInterval:drag?false:requestAccessRefresh.refetchInterval,
  });
  if (board.isError) return <div className="space-y-3">{header()}{selector(true)}<ErrorState error={board.error} onRetry={() => board.refetch()}/></div>;
  if (display.isError) return <div className="space-y-3">{header()}{selector(true)}<ErrorState error={display.error} onRetry={() => display.refetch()}/></div>;
  if (board.isPending || display.isPending || initialViews.isPending) return <div className="space-y-3">{header()}{selector(true)}<LoadingState/></div>;
  const locked=disabled||!!moving||dropping||board.isFetching||display.isFetching;
  const canCreate=board.data.active&&!!board.data.creation_contexts?.length;
  return <section className="space-y-3">
    {header(<Button size="sm" type="button" className="gap-1.5" disabled={locked||!canCreate} title={canCreate?"Новая заявка":"Нет разрешённого контекста создания"} onClick={()=>onCreateRequest({id:boardId,name:board.data.name,contexts:board.data.creation_contexts??[]})}><Plus className="size-4"/>Новая заявка</Button>)}
    {initialViews.isError&&<p className="text-xs text-muted-foreground">Не удалось загрузить назначенный вид. Используется стандартный вид доски.</p>}
    <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground"><span className="font-medium text-foreground">{board.data.name}{board.data.active?"":" (неактивна)"}</span><span role="status">{viewSource}</span></div>
    <form className="flex flex-wrap items-center gap-2" onSubmit={e=>{e.preventDefault();if(!locked)applyFilters({search:search.trim(),terminal:terminal==="all"?null:terminal==="done"});}}>
      <input aria-label="Поиск заявок на доске" placeholder="Поиск по названию или номеру" className="h-9 min-w-40 flex-1 rounded-md border bg-background px-3 text-sm sm:max-w-xs" maxLength={120} value={search} disabled={locked} onChange={e=>setSearch(e.target.value)}/>
      <select aria-label="Состояние заявок" className="h-9 rounded-md border bg-background px-2 text-sm" value={terminal} disabled={locked} onChange={e=>setTerminal(e.target.value)}><option value="all">Все состояния</option><option value="active">В работе</option><option value="done">Завершены</option></select>
      <select aria-label="Группировка на текущей странице колонки" className="h-9 rounded-md border bg-background px-2 text-sm" value={grouping} disabled={locked} onChange={e=>setGrouping(normalizeBoardGrouping(e.target.value))}><option value="none">Без группировки</option><option value="process">По процессу</option><option value="priority">По приоритету</option><option value="responsible">По ответственным</option></select>
      <Button size="sm" type="submit" disabled={locked}>Применить</Button>
      <Button size="sm" type="button" variant="ghost" disabled={locked} onClick={()=>{setSearch("");setTerminal("all");applyFilters(defaultBoardFilters);}}>Сбросить</Button>
      {selector(locked)}
    </form>
    <details className="rounded-md border bg-card/30 px-3 py-2"><summary className="cursor-pointer text-sm font-medium"><SlidersHorizontal className="mr-2 inline size-4"/>Представления</summary><div className="mt-2 grid gap-2 lg:grid-cols-2">
    <BoardSavedViews userId={userId} boardId={boardId} filters={filters} personalFields={personalFields} columns={board.data.columns} layout={columnLayout} grouping={grouping} disabled={locked}
      onApply={(next,fields,layout,group,name)=>{setGrouping(normalizeBoardGrouping(group));setViewSource(name?"Выбрано вручную — "+name:"Стандартный вид");setColumnLayout(layout??defaultColumnLayout);setSearch(next.search);setTerminal(next.terminal===null?"all":next.terminal?"done":"active");setPersonalFields(fields);applyFilters(next);}}/>
    <BoardSavedViews shared readOnly userId={userId} boardId={boardId} filters={filters} personalFields={personalFields} columns={board.data.columns} layout={columnLayout} grouping={grouping} disabled={locked}
      onApply={(next,fields,layout,group,name)=>{setGrouping(normalizeBoardGrouping(group));setViewSource(name?"Выбрано вручную — "+name:"Стандартный вид");setColumnLayout(layout??defaultColumnLayout);setSearch(next.search);setTerminal(next.terminal===null?"all":next.terminal?"done":"active");setPersonalFields(fields);applyFilters(next);}}/>
    </div></details>
    {wip.isError&&!(wip.error instanceof LocalApiError&&wip.error.code==="WIP_NOT_AVAILABLE")&&<p className="text-sm text-muted-foreground">Информационные лимиты недоступны. <Button type="button" variant="outline" size="sm" onClick={()=>void wip.refetch()}>Повторить загрузку WIP</Button></p>}
    {notice&&<p role="status" className="text-sm">{notice}</p>}
    {moving&&<BoardCardMove key={moving.card.id+":"+moving.card.revision+":"+(moving.target??"all")} userId={userId}
      source={{board_id:boardId,request_id:moving.card.id,source_column_id:moving.source,revision:moving.card.revision}}
      title={moving.card.title} target={moving.target} wipEnabled={!!wip.data&&!wip.isError} onClose={()=>setMoving(null)} onRefresh={refresh}/>}
    <div className={view==="kanban"?"flex min-h-[60vh] w-full min-w-0 items-stretch gap-2 overflow-x-auto overscroll-x-contain pb-3":"space-y-2"}>
      {applyBoardColumnLayout(board.data.columns,columnLayout).map(column => <Column key={column.id+":"+epoch} userId={userId} boardId={boardId} column={column} view={view} grouping={grouping} warning={!wip.isError&&!wip.isFetching?wip.data?.items.find(i=>i.column_id===column.id):undefined} filters={filters} fields={personalFields??display.data.card_fields}
        disabled={locked||!board.data.active}
        onOpenRequest={onOpenRequest}
        onMove={card=>openMove(card,column.id,null)}
        canReceive={!locked&&board.data.active&&view==="kanban"&&!!drag&&!!directBoardDrop(drag.options,drag.source,column.id)}
        highlighted={hovered===column.id} draggingId={drag?.source.request_id??null}
        onDragStart={card=>startDrag(card,column.id)} onDragEnd={clearDrag}
        onDragEnter={()=>setHovered(column.id)} onDragLeave={()=>setHovered(old=>old===column.id?null:old)}
        onDrop={()=>{void dropOn(column.id);}}
      />)}
    </div>
  </section>;
}

function Column({ userId, boardId, column, view, grouping, warning,filters,fields,disabled,canReceive,highlighted,draggingId,onOpenRequest,onMove,onDragStart,onDragEnd,onDragEnter,onDragLeave,onDrop }: { userId: string; boardId: string; column: BoardColumn; view:TaskListView; grouping:BoardGrouping; warning?:BoardWipWarning|undefined; filters:BoardFilters;fields:CardField[];disabled:boolean;canReceive:boolean;highlighted:boolean;draggingId:string|null;onOpenRequest:(id:string)=>void;onMove:(card:RequestRow)=>void;onDragStart:(card:RequestRow)=>void;onDragEnd:()=>void;onDragEnter:()=>void;onDragLeave:()=>void;onDrop:()=>void }) {
  const [cursors, setCursors] = useState<(string | null)[]>([null]);
  const before = cursors[cursors.length - 1] ?? null;
  const page = useQuery({
    queryKey: ["canonical-board-cards", userId, boardId, column.id, before,filters],
    queryFn: () => listFilteredBoardCards(boardId, column.id, before,filters),
    ...requestAccessRefresh,
    refetchInterval:draggingId?false:requestAccessRefresh.refetchInterval,
  });
  const accepts=view==="kanban"&&!disabled&&canReceive;
  function allowDrop(e:React.DragEvent<HTMLElement>){
    if(!e.dataTransfer.types.includes("application/x-crm-board-card"))return;
    if(!accepts){e.dataTransfer.dropEffect="none";return;}
    e.preventDefault();e.dataTransfer.dropEffect="move";onDragEnter();
  }
  return <section aria-label={column.name} data-drop-allowed={accepts?"true":undefined}
    className={view==="kanban"?("w-[min(17rem,85vw)] shrink-0 space-y-2 rounded-lg border p-2 transition-colors "+(accepts?(highlighted?"border-primary bg-primary/10 ring-1 ring-primary/50":"border-primary/40 bg-muted/30"):"bg-muted/30")):"min-w-0 space-y-2 rounded-lg border bg-card p-2"}
    onDragOver={allowDrop} onDragEnter={allowDrop}
    onDragLeave={e=>{if(!(e.relatedTarget instanceof Node)||!e.currentTarget.contains(e.relatedTarget))onDragLeave();}}
    onDrop={e=>{if(accepts&&e.dataTransfer.types.includes("application/x-crm-board-card")){e.preventDefault();onDrop();}}}>
    <div className="flex items-center justify-between gap-2"><h3 className="break-words text-sm font-semibold">{column.name}</h3>{page.data&&!page.isError&&!page.isFetching&&<span className="rounded-full bg-muted px-2 py-0.5 text-xs text-muted-foreground" title="Количество заявок на текущей странице">{page.data.items.length}{page.data.next_before!==null?"+":""}</span>}</div>
    <BoardWipStatus warning={warning}/>
    {page.isError ? <ErrorState error={page.error} onRetry={() => page.refetch()}/> :
      page.isPending || page.isFetching ? <LoadingState/> : page.data && <>
        {!page.data.items.length && <div className="flex min-h-20 flex-col items-center justify-center gap-1 rounded-md border border-dashed text-xs text-muted-foreground"><Inbox className="size-4"/>Нет заявок</div>}
        {page.data.items.length>0&&(view==="table"?<div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr className="border-b bg-muted/40 text-xs text-muted-foreground">{fields.includes("number")&&<th className="p-2">Номер</th>}<th className="p-2">Название</th>{fields.includes("process_name")&&<th className="p-2">Процесс</th>}{fields.includes("stage_name")&&<th className="p-2">Этап</th>}{fields.includes("terminal")&&<th className="p-2">Состояние</th>}{grouping!=="none"&&<th className="p-2">Группа</th>}<th className="p-2">Действия</th></tr></thead><tbody>{groupBoardCards(page.data.items,grouping).flatMap(group=>group.cards.map(card=><tr key={card.id} className="border-b last:border-0 hover:bg-muted/30">{fields.includes("number")&&<td className="p-2">{card.number}</td>}<td className="p-2"><button type="button" className="text-left font-medium hover:underline" disabled={disabled} onClick={()=>onOpenRequest(card.id)}>{card.title}</button></td>{fields.includes("process_name")&&<td className="p-2">{card.process_name}</td>}{fields.includes("stage_name")&&<td className="p-2">{card.stage_name}</td>}{fields.includes("terminal")&&<td className="p-2">{card.terminal?"Завершена":"В работе"}</td>}{grouping!=="none"&&<td className="p-2">{group.name}</td>}<td className="p-2">{!card.terminal&&<Button type="button" size="sm" variant="outline" disabled={disabled} onClick={()=>onMove(card)}>Переместить</Button>}</td></tr>))}</tbody></table></div>:groupBoardCards(page.data.items,grouping).map(group=><div key={group.id} className="space-y-2">{grouping!=="none"&&<h4 className="text-xs font-semibold text-muted-foreground">{group.name} · {group.cards.length}</h4>}{group.cards.map(card => <article key={card.id} className={"space-y-1 rounded-md border bg-card p-2 text-sm transition-opacity "+(!disabled&&!card.terminal?"cursor-grab active:cursor-grabbing ":"")+(draggingId===card.id?"opacity-50":"")} draggable={!disabled&&!card.terminal}
          onDragStart={e=>{if(disabled||card.terminal){e.preventDefault();return;}e.dataTransfer.setData("application/x-crm-board-card","move");e.dataTransfer.effectAllowed="move";onDragStart(card);}} onDragEnd={onDragEnd}>
          {fields.includes("number")&&<p className="text-xs text-muted-foreground">№ {card.number}</p>}
          <button type="button" className="block w-full break-words text-left font-medium hover:underline focus-visible:outline-ring" disabled={disabled} onClick={()=>onOpenRequest(card.id)}>{card.title}</button>
          {fields.includes("process_name")&&<p className="break-words text-muted-foreground">{card.process_name}</p>}
          {fields.includes("stage_name")&&<p className="break-words text-muted-foreground">{card.stage_name}</p>}
          {card.terminal ? (fields.includes("terminal")&&<p className="text-xs text-muted-foreground">Завершающий этап</p>):<Button type="button" size="sm" variant="outline" disabled={disabled} onClick={()=>onMove(card)}>Переместить</Button>}
        </article>)}</div>))}
        {(cursors.length>1||page.data.next_before!==null)&&<div className="flex gap-2">
          <Button size="sm" variant="outline" disabled={disabled||cursors.length === 1} onClick={() => setCursors(v => v.slice(0, -1))}>Назад</Button>
          <Button size="sm" variant="outline" disabled={disabled||page.data.next_before === null} onClick={() => {
            const next = page.data.next_before;
            if (next !== null) setCursors(v => [...v, next]);
          }}>Далее</Button>
        </div>}
      </>}
  </section>;
}

function groupBoardCards(cards:RequestRow[],grouping:BoardGrouping){
 if(grouping==="none")return [{id:"all",name:"",cards}];
 const groups=new Map<string,{id:string;name:string;cards:RequestRow[]}>();
 const labels:Record<string,string>={urgent:"Срочный",critical:"Критический",high:"Высокий",normal:"Обычный",low:"Низкий",unknown:"Не указан"};
 const rank=["critical","urgent","high","normal","low","unknown"];
 for(const card of cards){
  const id=grouping==="process"?card.process_id:grouping==="responsible"?card.responsible_group?.id??"unknown":card.priority??"unknown";
  const name=grouping==="process"?card.process_name:grouping==="responsible"?card.responsible_group?.name??"Нет данных об ответственном":labels[id]??id;
  let group=groups.get(id);
  if(!group){group={id,name,cards:[]};groups.set(id,group);}
  group.cards.push(card);
 }
 return [...groups.values()].sort((a,b)=>grouping==="responsible"?((["unassigned","multiple","unknown"].includes(a.id)?1:0)-(["unassigned","multiple","unknown"].includes(b.id)?1:0)||a.name.localeCompare(b.name,"ru")||a.id.localeCompare(b.id)):grouping==="process"?a.name.localeCompare(b.name,"ru"):(rank.includes(a.id)?rank.indexOf(a.id):rank.length)-(rank.includes(b.id)?rank.indexOf(b.id):rank.length)||a.id.localeCompare(b.id));
}
