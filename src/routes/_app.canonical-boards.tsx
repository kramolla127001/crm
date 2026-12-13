import {createFileRoute,Link} from "@tanstack/react-router";
import {useState} from "react";
import {useQuery,useQueryClient} from "@tanstack/react-query";
import {useMe} from "@/hooks/use-auth";
import {isSystemOwner} from "@/lib/permissions";
import {Button} from "@/components/ui/button";
import {PageHeader,LoadingState,ErrorState} from "@/components/common";
import {PrimaryBoardDesigner} from "@/components/boards/primary-board-designer";
import {BoardEditor} from "@/components/boards/canonical-board-editor";
import {BoardPersonalAccess} from "@/components/boards/board-personal-access";
import {BoardViewAssignments} from "@/components/boards/board-view-assignments";
import {BoardDisplaySettings} from "@/components/boards/board-display-settings";
import {BoardSavedViews} from "@/components/boards/board-saved-views";
import {BoardWipSettings} from "@/components/boards/board-wip-settings";
import {defaultBoardFilters,getBoard,getBoardDisplay,listBoards} from "@/lib/api/canonical-boards";
import {getBoardWipWarnings} from "@/lib/api/wip";

export const Route=createFileRoute("/_app/canonical-boards")({component:BoardSettingsPage});
export function BoardSettingsPage(){
 const me=useMe();
 return <div className="space-y-5"><div className="flex flex-wrap items-center justify-between gap-2"><PageHeader title="Настройки досок"/><Button asChild variant="outline"><Link to="/settings">Все настройки</Link></Button><Button asChild variant="outline"><Link to="/requests">К заявкам</Link></Button></div>
 {isSystemOwner(me)?<SettingsWorkspace key={me.id} userId={me.id}/>:<p role="status">Недостаточно прав для настройки досок.</p>}</div>;
}
function SettingsWorkspace({userId}:{userId:string}){
 const client=useQueryClient();
 const [offset,setOffset]=useState(0);
 const [selected,setSelected]=useState<string|null>(null);
 const [designing,setDesigning]=useState(false);
 const [editing,setEditing]=useState<{id:string|null;revision:string}|null>(null);
 const list=useQuery({queryKey:["canonical-board-list",userId,offset],queryFn:()=>listBoards(offset),retry:false,staleTime:0,gcTime:0});
 async function refresh(){
  await Promise.all(["canonical-board-list","canonical-board-view","canonical-board-display","canonical-board-wip","canonical-board-view-assignments","canonical-board-shared-views","canonical-board-initial-view","canonical-board-cards"].map(key=>client.invalidateQueries({queryKey:[key,userId]})));
 }
 function published(id:string){setDesigning(false);setEditing(null);setSelected(id);setOffset(0);void refresh();}
 if(list.isError)return <ErrorState error={list.error} onRetry={()=>list.refetch()}/>;
 if(list.isPending)return <LoadingState/>;
 const revision=list.data.configuration_revision;
 if(revision===undefined)return <p role="alert">Сервер не подтвердил права владельца на настройку досок.</p>;
 if(designing)return <PrimaryBoardDesigner onClose={()=>{setDesigning(false);void refresh();}} onPublished={published}/>;
 if(editing)return <BoardEditor key={editing.id??"new"} userId={userId} boardId={editing.id} revision={editing.revision} onClose={()=>{setEditing(null);void refresh();}} onSaved={board=>published(board.id)}/>;
 return <div className="space-y-4">
  <p className="text-sm text-muted-foreground">Здесь изменяется конфигурация досок и общих представлений. Работа с заявками находится в отдельном разделе.</p>
  <div className="flex flex-wrap gap-2"><Button disabled={list.isFetching} onClick={()=>setDesigning(true)}>Конструктор досок</Button><Button variant="outline" disabled={list.isFetching} onClick={()=>setEditing({id:null,revision})}>Дополнительная доска</Button><Button variant="outline" disabled={list.isFetching} onClick={()=>void refresh()}>Обновить настройки</Button></div>
  <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{list.data.items.map(board=><button type="button" key={board.id} aria-pressed={selected===board.id} disabled={list.isFetching} onClick={()=>setSelected(board.id)} className={"rounded-lg border bg-card p-4 text-left hover:bg-accent/40 "+(selected===board.id?"ring-2 ring-ring":"")}><h2 className="font-medium">{board.name}</h2><p className="text-sm text-muted-foreground">{board.active?"Активна":"Неактивна"}</p></button>)}</div>
  {!list.data.items.length&&<p className="text-sm text-muted-foreground">Досок пока нет. Создайте первую в конструкторе.</p>}
  {(offset>0||list.data.next_offset!==null)&&<div className="flex gap-2"><Button variant="outline" disabled={list.isFetching||offset===0} onClick={()=>{setSelected(null);setOffset(Math.max(0,offset-50));}}>Назад</Button><Button variant="outline" disabled={list.isFetching||list.data.next_offset===null} onClick={()=>{if(list.data.next_offset!==null){setSelected(null);setOffset(list.data.next_offset);}}}>Далее</Button></div>}
  {selected&&<BoardConfiguration key={selected} boardId={selected} userId={userId} onEdit={()=>setEditing({id:selected,revision})} onRefresh={refresh}/>}
 </div>;
}
function BoardConfiguration({boardId,userId,onEdit,onRefresh}:{boardId:string;userId:string;onEdit:()=>void;onRefresh:()=>Promise<void>}){
 const board=useQuery({queryKey:["canonical-board-view",userId,boardId],queryFn:()=>getBoard(boardId),retry:false,staleTime:0,gcTime:0});
 const display=useQuery({queryKey:["canonical-board-display",userId,boardId],queryFn:()=>getBoardDisplay(boardId),retry:false,staleTime:0,gcTime:0});
 const wip=useQuery({queryKey:["canonical-board-wip",userId,boardId],queryFn:()=>getBoardWipWarnings(boardId),retry:false,staleTime:0,gcTime:0});
 const [refreshVersion,setRefreshVersion]=useState(0);
 async function reload(){await onRefresh();setRefreshVersion(x=>x+1);}
 if(board.isError)return <ErrorState error={board.error} onRetry={()=>board.refetch()}/>;
 if(display.isError)return <ErrorState error={display.error} onRetry={()=>display.refetch()}/>;
 if(board.isPending||display.isPending)return <LoadingState/>;
 if(!("configuration_revision" in board.data)||display.data.configuration_revision===undefined)return <p role="alert">Сервер не подтвердил доступ к настройкам выбранной доски.</p>;
 const disabled=board.isFetching||display.isFetching;
 return <section className="space-y-3 rounded-lg border p-4">
  <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="text-lg font-semibold">{board.data.name}</h2><Button variant="outline" disabled={disabled} onClick={onEdit}>Колонки и название</Button></div>
  <BoardPersonalAccess userId={userId} boardId={boardId} disabled={disabled} onSaved={()=>void onRefresh()}/>
  <BoardDisplaySettings key={display.data.configuration_revision} boardId={boardId} display={display.data} disabled={disabled} onRefresh={reload}/>
  <BoardSavedViews shared manageFilters userId={userId} boardId={boardId} columns={board.data.columns} filters={defaultBoardFilters} personalFields={null} disabled={disabled} onApply={()=>{}}/>
  <BoardViewAssignments userId={userId} boardId={boardId} disabled={disabled}/>
  {wip.isError?<ErrorState error={wip.error} onRetry={()=>wip.refetch()}/>:wip.isPending?<LoadingState/>:wip.data.configuration_revision!==undefined&&<BoardWipSettings key={wip.data.configuration_revision+":"+refreshVersion} boardId={boardId} columns={board.data.columns} items={wip.data.items} revision={wip.data.configuration_revision} disabled={disabled||wip.isFetching} onRefresh={reload}/>}
 </section>;
}
