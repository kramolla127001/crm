import { useEffect, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { PrimaryBoardDesigner } from "@/components/boards/primary-board-designer";
import { BoardEditor } from "@/components/boards/canonical-board-editor";
import { BoardCardMove } from "@/components/boards/board-card-move";
import type { TaskListView } from "@/lib/task-view-preference";
import type { RequestRow } from "@/lib/api/requests";
import { BoardAudienceSettings } from "@/components/boards/board-audience-settings";
import { BoardViewAssignments } from "@/components/boards/board-view-assignments";
import { BoardSavedViews } from "@/components/boards/board-saved-views";
import { BoardWipSettings,BoardWipStatus } from "@/components/boards/board-wip-settings";
import { getBoardWipWarnings,type BoardWipWarning } from "@/lib/api/wip";
import { LocalApiError } from "@/lib/local-client";
import { BoardDisplaySettings } from "@/components/boards/board-display-settings";
import { applyBoardColumnLayout,defaultColumnLayout,getEffectiveBoardView,normalizeBoardGrouping,type BoardGrouping,type BoardColumnLayout,listBoards, getBoard, listFilteredBoardCards, getBoardDisplay, defaultBoardFilters, type BoardFilters, type CardField, type BoardColumn } from "@/lib/api/canonical-boards";

export function RequestBoardWorkspace({userId,onOpenRequest,onCreateRequest,view,allRequests,disabled=false}:{userId:string;onOpenRequest:(id:string)=>void;onCreateRequest:(board:{id:string;name:string;contexts:import("@/lib/api/canonical-boards").BoardCreationContext[]}|null)=>void;view:TaskListView;allRequests:React.ReactNode;disabled?:boolean}) {
  const [designing,setDesigning]=useState(false);
  const [offset, setOffset] = useState(0);
  const [selectedBoard, setSelected] = useState<string | null | undefined>(undefined);
  const [refresh, setRefresh] = useState(0);
  const [editing, setEditing] = useState<{id: string | null; revision: string} | null>(null);
  const list = useQuery({
    queryKey: ["canonical-board-list", userId, offset, refresh],
    queryFn: () => listBoards(offset),
    retry: false, staleTime: 0, gcTime: 0,
  });

  const selected=selectedBoard===undefined?(list.data?.items.find(b=>b.active)?.id??list.data?.items[0]?.id??null):selectedBoard;
  function changePage(next: number) {
    setSelected(undefined);
    setOffset(next);
  }

  if(designing)return <PrimaryBoardDesigner onClose={()=>{setDesigning(false);setRefresh(v=>v+1);}} onPublished={id=>{setDesigning(false);setSelected(id);setOffset(0);setRefresh(v=>v+1);}}/>;
  if (editing) return <div className="space-y-5"><PageHeader title="Конфигурация доски"/><BoardEditor key={editing.id ?? "new"} userId={userId} boardId={editing.id} revision={editing.revision}
    onClose={()=>{setEditing(null);setRefresh(v=>v+1);}}
    onSaved={board=>{setEditing(null);setSelected(board.id);setOffset(0);setRefresh(v=>v+1);}}/></div>;

  return <div className="space-y-5">
    <p className="text-sm text-muted-foreground">
      Основная доска определяет колонки и переходы заявок. Дополнительные представления показывают те же заявки.
      Доступ к доске не даёт дополнительных прав на заявки.
    </p>
    <div className="flex flex-wrap gap-2">
      <Button variant="outline" disabled={disabled||list.isFetching} onClick={() => setRefresh(v => v + 1)}>Обновить доски и карточки</Button>
    </div>
    {list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()}/> :
      list.isPending || list.isFetching ? <LoadingState/> : list.data && <>
        <label className="block max-w-md text-sm font-medium">
          Доступная доска
          <select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected ?? ""}
            disabled={disabled} onChange={event => setSelected(event.target.value || null)}>
            <option value="">Все доступные заявки (таблица)</option>
            {list.data.items.map(board => <option key={board.id} value={board.id}>
              {board.name}{board.active ? "" : " (неактивна)"}
            </option>)}
          </select>
        </label>
        {list.data.configuration_revision !== undefined && <div className="flex flex-wrap gap-2">
          <Button disabled={disabled} onClick={()=>setDesigning(true)}>Конструктор досок</Button>
          <Button disabled={disabled} variant="outline" onClick={()=>setEditing({id:null,revision:list.data.configuration_revision!})}>Дополнительная доска</Button>
          {selected && list.data.items.some(b=>b.id===selected) && <Button variant="outline" onClick={()=>setEditing({id:selected,revision:list.data.configuration_revision!})}>Настройки представления</Button>}
        </div>}
        {!list.data.items.length && <p className="text-sm text-muted-foreground">Нет доступных досок.</p>}
        <div className="flex gap-2">
          <Button variant="outline" disabled={disabled||offset === 0} onClick={() => changePage(Math.max(0, offset - 50))}>Предыдущие доски</Button>
          <Button variant="outline" disabled={disabled||list.data.next_offset === null} onClick={() => {
            if (list.data.next_offset !== null) changePage(list.data.next_offset);
          }}>Следующие доски</Button>
        </div>
        {selected===null&&<><Button disabled={disabled} onClick={()=>onCreateRequest(null)}>Создать заявку</Button>{allRequests}</>}
        {selected && list.data.items.some(board => board.id === selected) &&
          <Board key={selected + ":" + refresh} userId={userId} boardId={selected} view={view} onOpenRequest={onOpenRequest} onCreateRequest={onCreateRequest} disabled={disabled}/>}
      </>}
  </div>;
}

type MoveSelection={card:RequestRow;source:string;target:string|null};

function Board({ userId, boardId,onOpenRequest,onCreateRequest,disabled,view }: { userId: string; boardId: string;onOpenRequest:(id:string)=>void;onCreateRequest:(board:{id:string;name:string;contexts:import("@/lib/api/canonical-boards").BoardCreationContext[]}|null)=>void;disabled:boolean;view:TaskListView }) {
  const client=useQueryClient();
  const [moving,setMoving]=useState<MoveSelection|null>(null);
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
  const display=useQuery({queryKey:["canonical-board-display",userId,boardId],queryFn:()=>getBoardDisplay(boardId),retry:false,staleTime:0,gcTime:0});
  const wip=useQuery({queryKey:["canonical-board-wip",userId,boardId],queryFn:()=>getBoardWipWarnings(boardId),retry:false,staleTime:0,gcTime:0});
  const [wipRefresh,setWipRefresh]=useState(0);
  async function refreshWip(){
    const result=await wip.refetch();
    if(result.isError)throw result.error;
    setWipRefresh(v=>v+1);
    void display.refetch();
    void client.invalidateQueries({queryKey:["canonical-board-list",userId]});
  }
  function applyFilters(next:BoardFilters){dragged.current=null;setFilters(next);setEpoch(v=>v+1);}

  const dragged=useRef<{card:RequestRow;source:string}|null>(null);
  function openMove(card:RequestRow,source:string,target:string|null){
    if(disabled||moving||card.terminal)return;
    dragged.current=null;setNotice("");setMoving({card,source,target});
  }
  function refresh(message:string){
    setMoving(null);dragged.current=null;setNotice(message);setEpoch(v=>v+1);
    void client.invalidateQueries({queryKey:["canonical-board-view",userId,boardId]});
    void client.invalidateQueries({queryKey:["canonical-board-cards",userId]});
    void client.invalidateQueries({queryKey:["canonical-requests",userId]});
    void client.invalidateQueries({queryKey:["canonical-request-detail",userId]});
    void client.invalidateQueries({queryKey:["canonical-history",userId]});
    void client.invalidateQueries({queryKey:["canonical-participants",userId]});
    void client.invalidateQueries({queryKey:["canonical-wip-audit",userId]});
    void client.invalidateQueries({queryKey:["canonical-board-wip",userId,boardId]});
  }
  const board = useQuery({
    queryKey: ["canonical-board-view", userId, boardId],
    queryFn: () => getBoard(boardId),
    retry: false, staleTime: 0, gcTime: 0,
  });
  if (board.isError) return <ErrorState error={board.error} onRetry={() => board.refetch()}/>;
  if (display.isError) return <ErrorState error={display.error} onRetry={() => display.refetch()}/>;
  if (board.isPending || board.isFetching || display.isPending || display.isFetching || initialViews.isPending) return <LoadingState/>;
  return <section className="space-y-3">
    {initialViews.isError&&<p className="text-sm text-muted-foreground">Не удалось загрузить назначенный вид по умолчанию. Используется стандартный вид доски.</p>}
    <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="text-lg font-semibold">{board.data.name}{board.data.active ? "" : " (неактивна)"}</h2><Button disabled={disabled||!!moving||!board.data.active||!board.data.creation_contexts?.length} onClick={()=>onCreateRequest({id:boardId,name:board.data.name,contexts:board.data.creation_contexts??[]})}>Создать заявку</Button></div>
    {!board.data.creation_contexts?.length&&<p className="text-sm text-muted-foreground">Нет доступных вариантов создания на этой доске. Для создания вне доски выберите «Все доступные заявки».</p>}
    {view==="kanban"&&<p className="text-sm text-muted-foreground">Перетащите карточку в другую колонку или используйте кнопку «Переместить». Изменения выполняются только после проверки перехода сервером.</p>}
    <p className="text-sm text-muted-foreground" role="status">Источник представления: {viewSource}</p>
    <label className="block text-sm">Группировка на текущей странице колонки<select className="ml-2 rounded border bg-background p-2" value={grouping} disabled={disabled||!!moving} onChange={e=>setGrouping(normalizeBoardGrouping(e.target.value))}><option value="none">Без группировки</option><option value="process">По процессу</option><option value="priority">По приоритету</option><option value="responsible">По ответственным</option></select></label>
    <form className="flex flex-wrap items-end gap-2" onSubmit={e=>{e.preventDefault();if(!disabled&&!moving)applyFilters({search:search.trim(),terminal:terminal==="all"?null:terminal==="done"});}}>
      <label className="block text-sm">Поиск по названию или номеру<input aria-label="Поиск заявок на доске" className="mt-1 block rounded-md border bg-background p-2" maxLength={120} value={search} disabled={disabled||!!moving} onChange={e=>setSearch(e.target.value)}/></label>
      <label className="block text-sm">Состояние<select aria-label="Состояние заявок" className="mt-1 block rounded-md border bg-background p-2" value={terminal} disabled={disabled||!!moving} onChange={e=>setTerminal(e.target.value)}><option value="all">Все</option><option value="active">В работе</option><option value="done">Завершены</option></select></label>
      <Button type="submit" disabled={disabled||!!moving}>Применить</Button>
      <Button type="button" variant="outline" disabled={disabled||!!moving} onClick={()=>{setSearch("");setTerminal("all");applyFilters(defaultBoardFilters);}}>Сбросить</Button>
    </form>
    <BoardSavedViews userId={userId} boardId={boardId} filters={filters} personalFields={personalFields} columns={board.data.columns} layout={columnLayout} grouping={grouping} disabled={disabled||!!moving}
      onApply={(next,fields,layout,group,name)=>{setGrouping(normalizeBoardGrouping(group));setViewSource(name?"Выбрано вручную — "+name:"Стандартный вид");setColumnLayout(layout??defaultColumnLayout);setSearch(next.search);setTerminal(next.terminal===null?"all":next.terminal?"done":"active");setPersonalFields(fields);applyFilters(next);}}/>
    <BoardSavedViews shared userId={userId} boardId={boardId} filters={filters} personalFields={personalFields} columns={board.data.columns} layout={columnLayout} grouping={grouping} disabled={disabled||!!moving}
      onApply={(next,fields,layout,group,name)=>{setGrouping(normalizeBoardGrouping(group));setViewSource(name?"Выбрано вручную — "+name:"Стандартный вид");setColumnLayout(layout??defaultColumnLayout);setSearch(next.search);setTerminal(next.terminal===null?"all":next.terminal?"done":"active");setPersonalFields(fields);applyFilters(next);}}/>
    {display.data.configuration_revision!==undefined&&<BoardViewAssignments userId={userId} boardId={boardId} disabled={disabled||!!moving}/>}
    {display.data.configuration_revision!==undefined&&<BoardAudienceSettings userId={userId} boardId={boardId} disabled={disabled||!!moving} onSaved={()=>{void display.refetch();void client.invalidateQueries({queryKey:["canonical-board-list",userId]});}}/>}
    {display.data.configuration_revision!==undefined&&<BoardDisplaySettings key={display.data.configuration_revision} boardId={boardId} display={display.data} disabled={disabled||!!moving} onRefresh={()=>display.refetch()}/>}
    {wip.isError&&!(wip.error instanceof LocalApiError&&wip.error.code==="WIP_NOT_AVAILABLE")&&<p className="text-sm text-muted-foreground">Информационные лимиты недоступны. <Button type="button" variant="outline" size="sm" onClick={()=>void wip.refetch()}>Повторить загрузку WIP</Button></p>}
    {!wip.isError&&!wip.isFetching&&wip.data?.configuration_revision!==undefined&&<BoardWipSettings key={wip.data.configuration_revision+":"+wipRefresh} boardId={boardId} columns={board.data.columns} items={wip.data.items} revision={wip.data.configuration_revision} disabled={disabled||!!moving} onRefresh={refreshWip}/>}
    {notice&&<p role="status" className="text-sm">{notice}</p>}
    {moving&&<BoardCardMove key={moving.card.id+":"+moving.card.revision+":"+(moving.target??"all")} userId={userId}
      source={{board_id:boardId,request_id:moving.card.id,source_column_id:moving.source,revision:moving.card.revision}}
      title={moving.card.title} target={moving.target} wipEnabled={!!wip.data&&!wip.isError} onClose={()=>setMoving(null)} onRefresh={refresh}/>}
    <div className={view==="kanban"?"flex items-start gap-3 overflow-x-auto pb-3":"space-y-3"}>
      {applyBoardColumnLayout(board.data.columns,columnLayout).map(column => <Column key={column.id+":"+epoch} userId={userId} boardId={boardId} column={column} view={view} grouping={grouping} warning={!wip.isError&&!wip.isFetching?wip.data?.items.find(i=>i.column_id===column.id):undefined} filters={filters} fields={personalFields??display.data.card_fields}
        disabled={disabled||!!moving||!board.data.active}
        onOpenRequest={onOpenRequest}
        onMove={card=>openMove(card,column.id,null)}
        onDragStart={card=>{dragged.current={card,source:column.id};}}
        onDragEnd={()=>{dragged.current=null;}}
        onDrop={()=>{const payload=dragged.current;dragged.current=null;if(payload&&payload.source!==column.id)openMove(payload.card,payload.source,column.id);}}
      />)}
    </div>
  </section>;
}

function Column({ userId, boardId, column, view, grouping, warning,filters,fields,disabled,onOpenRequest,onMove,onDragStart,onDragEnd,onDrop }: { userId: string; boardId: string; column: BoardColumn; view:TaskListView; grouping:BoardGrouping; warning?:BoardWipWarning|undefined; filters:BoardFilters;fields:CardField[];disabled:boolean;onOpenRequest:(id:string)=>void;onMove:(card:RequestRow)=>void;onDragStart:(card:RequestRow)=>void;onDragEnd:()=>void;onDrop:()=>void }) {
  const [cursors, setCursors] = useState<(string | null)[]>([null]);
  const before = cursors[cursors.length - 1] ?? null;
  const page = useQuery({
    queryKey: ["canonical-board-cards", userId, boardId, column.id, before,filters],
    queryFn: () => listFilteredBoardCards(boardId, column.id, before,filters),
    retry: false, staleTime: 0, gcTime: 0,
  });
  return <section aria-label={column.name} className={view==="kanban"?"w-72 shrink-0 space-y-3 rounded-lg border bg-muted/30 p-3":"min-w-0 space-y-3 rounded-lg border bg-card p-3"}
    onDragOver={e=>{if(view==="kanban"&&!disabled&&e.dataTransfer.types.includes("application/x-crm-board-card")){e.preventDefault();e.dataTransfer.dropEffect="move";}}}
    onDrop={e=>{if(view==="kanban"&&!disabled&&e.dataTransfer.types.includes("application/x-crm-board-card")){e.preventDefault();onDrop();}}}>
    <h3 className="font-semibold break-words">{column.name}</h3>
    <BoardWipStatus warning={warning}/>
    {page.isError ? <ErrorState error={page.error} onRetry={() => page.refetch()}/> :
      page.isPending || page.isFetching ? <LoadingState/> : page.data && <>
        {!page.data.items.length && <p className="text-sm text-muted-foreground">Нет доступных заявок.</p>}
        {view==="table"?<div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr className="border-b">{fields.includes("number")&&<th className="p-2">Номер</th>}<th className="p-2">Название</th>{fields.includes("process_name")&&<th className="p-2">Процесс</th>}{fields.includes("stage_name")&&<th className="p-2">Этап</th>}{fields.includes("terminal")&&<th className="p-2">Состояние</th>}{grouping!=="none"&&<th className="p-2">Группа</th>}<th className="p-2">Действия</th></tr></thead><tbody>{groupBoardCards(page.data.items,grouping).flatMap(group=>group.cards.map(card=><tr key={card.id} className="border-b last:border-0">{fields.includes("number")&&<td className="p-2">{card.number}</td>}<td className="p-2"><button type="button" className="text-left font-medium hover:underline" disabled={disabled} onClick={()=>onOpenRequest(card.id)}>{card.title}</button></td>{fields.includes("process_name")&&<td className="p-2">{card.process_name}</td>}{fields.includes("stage_name")&&<td className="p-2">{card.stage_name}</td>}{fields.includes("terminal")&&<td className="p-2">{card.terminal?"Завершена":"В работе"}</td>}{grouping!=="none"&&<td className="p-2">{group.name}</td>}<td className="p-2">{!card.terminal&&<Button type="button" size="sm" variant="outline" disabled={disabled} onClick={()=>onMove(card)}>Переместить</Button>}</td></tr>))}</tbody></table></div>:groupBoardCards(page.data.items,grouping).map(group=><div key={group.id} className="space-y-2">{grouping!=="none"&&<h4 className="text-xs font-semibold text-muted-foreground">{group.name} · {group.cards.length}</h4>}{group.cards.map(card => <article key={card.id} className="space-y-1 rounded-md border bg-card p-3 text-sm" draggable={!disabled&&!card.terminal}
          onDragStart={e=>{if(disabled||card.terminal){e.preventDefault();return;}e.dataTransfer.setData("application/x-crm-board-card","move");e.dataTransfer.effectAllowed="move";onDragStart(card);}} onDragEnd={onDragEnd}>
          {fields.includes("number")&&<p className="text-xs text-muted-foreground">№ {card.number}</p>}
          <button type="button" className="block w-full break-words text-left font-medium hover:underline focus-visible:outline-ring" disabled={disabled} onClick={()=>onOpenRequest(card.id)}>{card.title}</button>
          {fields.includes("process_name")&&<p className="break-words text-muted-foreground">{card.process_name}</p>}
          {fields.includes("stage_name")&&<p className="break-words text-muted-foreground">{card.stage_name}</p>}
          {card.terminal ? (fields.includes("terminal")&&<p className="text-xs text-muted-foreground">Завершающий этап</p>):<Button type="button" size="sm" variant="outline" disabled={disabled} onClick={()=>onMove(card)}>Переместить</Button>}
        </article>)}</div>)}
        <div className="flex gap-2">
          <Button size="sm" variant="outline" disabled={cursors.length === 1} onClick={() => setCursors(v => v.slice(0, -1))}>Назад</Button>
          <Button size="sm" variant="outline" disabled={page.data.next_before === null} onClick={() => {
            const next = page.data.next_before;
            if (next !== null) setCursors(v => [...v, next]);
          }}>Далее</Button>
        </div>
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
