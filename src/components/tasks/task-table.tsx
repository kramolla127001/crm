import { useEffect, useMemo, useRef, useState } from "react";
import { Link, useNavigate } from "@tanstack/react-router";
import { ArrowDown, ArrowUp, ChevronLeft, ChevronRight, Zap } from "lucide-react";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Button } from "@/components/ui/button";
import {
 TASK_TABLE_PAGE_SIZE, clampTaskTablePage, getTaskTablePageCount, taskTablePageItems,
} from "@/lib/task-table-pagination";
import { cn } from "@/lib/utils";
import { fmtDate, fmtDateTime, isOverdue } from "@/lib/format";
import { needsMyAction } from "@/lib/permissions";
import type { Profile, Task } from "@/lib/types";
import { DeadlineLabel, PersonChip, PriorityDot, WorkflowStageBadges } from "@/components/common";

type SortKey = "number" | "created_at" | "deadline_at";

function Th({ k, children, className, sort, onSort }: { k?: SortKey; children: React.ReactNode; className?: string; sort: {key:SortKey;dir:1|-1}; onSort:(key:SortKey)=>void }) {
  return (
    <TableHead className={cn("whitespace-nowrap text-xs", className)}>
      {k ? (
        <button
          type="button"
          className="inline-flex items-center gap-1 hover:text-foreground"
          onClick={() => onSort(k)}
        >
          {children}
          {sort.key === k && (sort.dir === 1 ? <ArrowUp className="size-3" /> : <ArrowDown className="size-3" />)}
        </button>
      ) : children}
    </TableHead>
  );
}

export function TaskTable({
 tasks, me, totalCount=tasks.length, filterKey="",
}:{
 tasks:Task[];
 me:Profile;
 /** Access-controlled total before table filters are applied. */
 totalCount?:number;
 /** Stable signature of the active task filters; used to reset the page. */
 filterKey?:string;
}) {
  const navigate = useNavigate();
  const [sort, setSort] = useState<{ key: SortKey; dir: 1 | -1 }>({ key: "number", dir: -1 });
  const [page,setPage]=useState(1);
  const scrollContainer=useRef<HTMLDivElement>(null);
  const totalPages=getTaskTablePageCount(tasks.length);
  const currentPage=clampTaskTablePage(page,totalPages);

  // Filter/scope changes start at page one; live task deletions clamp the page.
  // The table stays mounted beneath its child task modal, preserving this state.
  useEffect(()=>{
    setPage(1);
    if(scrollContainer.current)scrollContainer.current.scrollTop=0;
  },[filterKey]);
  useEffect(()=>{
    setPage(old=>clampTaskTablePage(old,totalPages));
  },[totalPages]);
  const goToPage=(target:number)=>{
    setPage(clampTaskTablePage(target,totalPages));
    if(scrollContainer.current)scrollContainer.current.scrollTop=0;
  };
  const changeSort=(key:SortKey)=>{
    setSort(previous=>({key,dir:previous.key===key?((-previous.dir) as 1|-1):-1}));
    goToPage(1);
  };

  const sorted = useMemo(() => {
    const val = (task: Task): number => {
      if (sort.key === "number") return task.number;
      if (sort.key === "created_at") return new Date(task.created_at).getTime();
      return task.deadline_at ? new Date(task.deadline_at).getTime() : Number.MAX_SAFE_INTEGER;
    };
    return [...tasks].sort((a, b) => (val(a) - val(b)) * sort.dir);
  }, [tasks, sort]);

  const pageTasks=useMemo(
    ()=>sorted.slice((currentPage-1)*TASK_TABLE_PAGE_SIZE,currentPage*TASK_TABLE_PAGE_SIZE),
    [sorted,currentPage],
  );
  const start=tasks.length===0?0:(currentPage-1)*TASK_TABLE_PAGE_SIZE+1;
  const end=Math.min(currentPage*TASK_TABLE_PAGE_SIZE,tasks.length);



  return (
    <div className="flex min-h-0 w-full min-w-0 flex-1 flex-col overflow-hidden rounded-lg border bg-card">
      <div ref={scrollContainer} data-task-table-scroll
       className="min-h-0 min-w-0 flex-1 overflow-auto">
      <Table className="w-full min-w-[45rem] table-auto">
        <TableHeader>
          <TableRow>
            <Th sort={sort} onSort={changeSort} k="number">№</Th>
            <Th sort={sort} onSort={changeSort}>Заявка</Th>
            <Th sort={sort} onSort={changeSort}>AI-креатор</Th>
            <Th sort={sort} onSort={changeSort}>Статус</Th>
            <Th sort={sort} onSort={changeSort} k="created_at">Создана</Th>
            <Th sort={sort} onSort={changeSort} k="deadline_at">Срок</Th>
          </TableRow>
        </TableHeader>
        <TableBody>
          {pageTasks.length===0&&<TableRow>
            <TableCell colSpan={6} className="py-12 text-center text-sm text-muted-foreground">
              По выбранным фильтрам заявки не найдены.
            </TableCell>
          </TableRow>}
          {pageTasks.map((task) => {
            const myTurn = needsMyAction(task, me);
            return (
              <TableRow
                key={task.id}
                onClick={() => navigate({ to: "/tasks/$taskId", params: { taskId: task.id }, search: (prev) => ({ ...prev, action: undefined }), resetScroll: false })}
                title="Нажмите, чтобы открыть полную карточку заявки"
                className={cn(
                  "group cursor-pointer transition-colors hover:bg-accent/40 focus-within:bg-accent/40",
                  isOverdue(task) && "bg-tone-danger/5",
                )}
              >
                <TableCell className="whitespace-nowrap">
                  <span className="inline-flex items-center gap-2 font-mono text-xs">
                    <PriorityDot priority={task.priority} />
                    {task.number}
                    {myTurn && <Zap className="size-3 text-primary" aria-label="Требуется ваше действие" />}
                  </span>
                </TableCell>
                <TableCell>
                  <Link
                    to="/tasks/$taskId"
                    params={{ taskId: task.id }}
                    search={(prev) => ({ ...prev, action: undefined })}
                    resetScroll={false}
                    onClick={(event) => event.stopPropagation()}
                    className="block min-w-0 rounded-sm outline-none focus-visible:ring-2 focus-visible:ring-ring"
                    aria-label={`Открыть заявку №${task.number}, артикул ${task.ld_article || "не указан"}`}
                  >
                    <span className="block truncate text-sm font-medium" title={task.ld_article || undefined}>
                      {task.ld_article || "Без артикула"}
                    </span>
                    <span className="mt-0.5 block truncate text-xs text-muted-foreground" title={task.category?.name ?? undefined}>
                      {task.category?.name ?? "Без категории"}
                    </span>
                  </Link>
                </TableCell>
                <TableCell className="max-w-44 truncate text-xs">
                  <PersonChip person={task.creator} />
                </TableCell>
                <TableCell><WorkflowStageBadges task={task} /></TableCell>
                <TableCell className="whitespace-nowrap text-xs text-muted-foreground" title={fmtDateTime(task.created_at)}>
                  {fmtDate(task.created_at)}
                </TableCell>
                <TableCell className="whitespace-nowrap text-xs">
                  <DeadlineLabel task={task} compact />
                </TableCell>
              </TableRow>
            );
          })}
        </TableBody>
      </Table>
      </div>
      <footer aria-label="Пагинация таблицы заявок"
       className="grid shrink-0 grid-cols-1 items-center gap-x-4 gap-y-2 border-t bg-card px-3 py-2 sm:grid-cols-[minmax(0,1fr)_auto_minmax(0,1fr)] sm:px-4">
        <div className="flex min-w-0 flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted-foreground sm:col-start-1">
          <span>Всего заявок: <strong className="font-semibold text-foreground">{totalCount}</strong></span>
          {tasks.length!==totalCount&&<span>По фильтрам: <strong className="font-semibold text-foreground">{tasks.length}</strong></span>}
          <span className="whitespace-nowrap">Показано: {start}–{end} из {tasks.length}</span>
        </div>
        <nav aria-label="Страницы таблицы заявок"
         className="flex min-w-0 max-w-full items-center justify-self-center gap-1 overflow-x-auto sm:col-start-2">
          <Button type="button" variant="outline" size="sm" className="size-8 shrink-0 p-0"
           aria-label="Предыдущая страница" title="Предыдущая страница"
           disabled={currentPage<=1} onClick={()=>goToPage(currentPage-1)}>
            <ChevronLeft aria-hidden="true"/>
          </Button>
          {taskTablePageItems(currentPage,totalPages).map((item,index)=>
            item==="ellipsis"
              ?<span key={`dots-${index}`} aria-hidden="true"
                className="flex size-8 shrink-0 items-center justify-center text-sm text-muted-foreground">…</span>
              :<Button type="button" key={item} size="sm"
                variant={item===currentPage?"default":"ghost"}
                className="size-8 shrink-0 p-0 tabular-nums"
                aria-label={`Страница ${item}`}
                aria-current={item===currentPage?"page":undefined}
                onClick={()=>goToPage(item)}>{item}</Button>
          )}
          <Button type="button" variant="outline" size="sm" className="size-8 shrink-0 p-0"
           aria-label="Следующая страница" title="Следующая страница"
           disabled={currentPage>=totalPages} onClick={()=>goToPage(currentPage+1)}>
            <ChevronRight aria-hidden="true"/>
          </Button>
        </nav>
        <div aria-hidden="true" className="hidden sm:col-start-3 sm:block" />
      </footer>
    </div>
  );
}
