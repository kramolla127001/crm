import { createFileRoute, Link } from "@tanstack/react-router";
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { PageHeader, LoadingState, ErrorState } from "@/components/common";
import { useMe } from "@/hooks/use-auth";
import { BoardEditor } from "@/components/boards/canonical-board-editor";
import { listBoards, getBoard, listBoardCards, type BoardColumn } from "@/lib/api/canonical-boards";

export const Route = createFileRoute("/_app/canonical-boards")({ component: CanonicalBoardsPage });

function CanonicalBoardsPage() {
  const me = useMe();
  return <Workspace key={me.id} userId={me.id}/>;
}

function Workspace({ userId }: { userId: string }) {
  const [offset, setOffset] = useState(0);
  const [selected, setSelected] = useState<string | null>(null);
  const [refresh, setRefresh] = useState(0);
  const [editing, setEditing] = useState<{id: string | null; revision: string} | null>(null);
  const list = useQuery({
    queryKey: ["canonical-board-list", userId, offset, refresh],
    queryFn: () => listBoards(offset),
    retry: false, staleTime: 0, gcTime: 0,
  });

  function changePage(next: number) {
    setSelected(null);
    setOffset(next);
  }

  if (editing) return <div className="space-y-5"><PageHeader title="Универсальные доски"/><BoardEditor key={editing.id ?? "new"} userId={userId} boardId={editing.id} revision={editing.revision}
    onClose={()=>{setEditing(null);setRefresh(v=>v+1);}}
    onSaved={board=>{setEditing(null);setSelected(board.id);setOffset(0);setRefresh(v=>v+1);}}/></div>;

  return <div className="space-y-5">
    <PageHeader title="Универсальные доски"/>
    <p className="text-sm text-muted-foreground">
      Доски объединяют этапы опубликованных процессов. Карточки показывают те же заявки, что и универсальный список.
      Доступ к доске не даёт дополнительных прав на заявки.
    </p>
    <div className="flex flex-wrap gap-2">
      <Button variant="outline" disabled={list.isFetching} onClick={() => setRefresh(v => v + 1)}>Обновить доски и карточки</Button>
      <Button variant="outline" asChild><Link to="/requests">Универсальные заявки</Link></Button>
    </div>
    {list.isError ? <ErrorState error={list.error} onRetry={() => list.refetch()}/> :
      list.isPending || list.isFetching ? <LoadingState/> : list.data && <>
        <label className="block max-w-md text-sm font-medium">
          Доступная доска
          <select className="mt-1 block w-full rounded-md border bg-background p-2" value={selected ?? ""}
            onChange={event => setSelected(event.target.value || null)}>
            <option value="">Выберите доску</option>
            {list.data.items.map(board => <option key={board.id} value={board.id}>
              {board.name}{board.active ? "" : " (неактивна)"}
            </option>)}
          </select>
        </label>
        {list.data.configuration_revision !== undefined && <div className="flex flex-wrap gap-2">
          <Button onClick={()=>setEditing({id:null,revision:list.data.configuration_revision!})}>Создать доску</Button>
          {selected && list.data.items.some(b=>b.id===selected) && <Button variant="outline" onClick={()=>setEditing({id:selected,revision:list.data.configuration_revision!})}>Настройки доски</Button>}
        </div>}
        {!list.data.items.length && <p className="text-sm text-muted-foreground">Нет доступных досок.</p>}
        <div className="flex gap-2">
          <Button variant="outline" disabled={offset === 0} onClick={() => changePage(Math.max(0, offset - 50))}>Предыдущие доски</Button>
          <Button variant="outline" disabled={list.data.next_offset === null} onClick={() => {
            if (list.data.next_offset !== null) changePage(list.data.next_offset);
          }}>Следующие доски</Button>
        </div>
        {selected && list.data.items.some(board => board.id === selected) &&
          <Board key={selected + ":" + refresh} userId={userId} boardId={selected}/>}
      </>}
  </div>;
}

function Board({ userId, boardId }: { userId: string; boardId: string }) {
  const board = useQuery({
    queryKey: ["canonical-board-view", userId, boardId],
    queryFn: () => getBoard(boardId),
    retry: false, staleTime: 0, gcTime: 0,
  });
  if (board.isError) return <ErrorState error={board.error} onRetry={() => board.refetch()}/>;
  if (board.isPending || board.isFetching) return <LoadingState/>;
  return <section className="space-y-3">
    <h2 className="text-lg font-semibold">{board.data.name}{board.data.active ? "" : " (неактивна)"}</h2>
    <p className="text-sm text-muted-foreground">Режим просмотра. Изменение этапа выполняется в карточке универсальной заявки.</p>
    <div className="flex items-start gap-3 overflow-x-auto pb-3">
      {board.data.columns.map(column => <Column key={column.id} userId={userId} boardId={boardId} column={column}/>)}
    </div>
  </section>;
}

function Column({ userId, boardId, column }: { userId: string; boardId: string; column: BoardColumn }) {
  const [cursors, setCursors] = useState<(string | null)[]>([null]);
  const before = cursors[cursors.length - 1] ?? null;
  const page = useQuery({
    queryKey: ["canonical-board-cards", userId, boardId, column.id, before],
    queryFn: () => listBoardCards(boardId, column.id, before),
    retry: false, staleTime: 0, gcTime: 0,
  });
  return <section aria-label={column.name} className="w-72 shrink-0 space-y-3 rounded-lg border bg-muted/30 p-3">
    <h3 className="font-semibold break-words">{column.name}</h3>
    {page.isError ? <ErrorState error={page.error} onRetry={() => page.refetch()}/> :
      page.isPending || page.isFetching ? <LoadingState/> : page.data && <>
        {!page.data.items.length && <p className="text-sm text-muted-foreground">Нет доступных заявок.</p>}
        {page.data.items.map(card => <article key={card.id} className="space-y-1 rounded-md border bg-card p-3 text-sm">
          <p className="text-xs text-muted-foreground">№ {card.number}</p>
          <h4 className="break-words font-medium">{card.title}</h4>
          <p className="break-words text-muted-foreground">{card.process_name} / {card.stage_name}</p>
          {card.terminal && <p className="text-xs text-muted-foreground">Завершающий этап</p>}
        </article>)}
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
